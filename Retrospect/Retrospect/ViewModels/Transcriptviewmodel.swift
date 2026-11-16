import Foundation
import Combine
import AVFoundation
import SwiftUI

// MARK: - Google Docs Content Structure
struct GoogleDocsContent {
    let includedDocuments: [String] // Document names that were included
    let failedDocuments: [String] // Document names that failed to load
    let contentText: String // Combined content text
    let totalCharacters: Int // Total characters across all documents
}

// MARK: - Reference Tracking System
struct ContentReference {
    let id = UUID()
    let type: ReferenceType
    let name: String
    let isIncluded: Bool
    
    enum ReferenceType {
        case userText
        case goals
        case onboarding
        case healthData
        case document(String) // Document ID or name
        case journal(String) // Journal ID or date
        
        var icon: String {
            switch self {
            case .userText: return "text.quote"
            case .goals: return "target"
            case .onboarding: return "sparkles"
            case .healthData: return "heart.fill"
            case .document: return "doc.text"
            case .journal: return "book.closed"
            }
        }
        
        var color: String {
            switch self {
            case .userText: return "blue"
            case .goals: return "green"
            case .onboarding: return "yellow"
            case .healthData: return "red"
            case .document: return "purple"
            case .journal: return "orange"
            }
        }
    }
}


class TranscriptViewModel: ObservableObject {
    @Published var transcript: TranscriptModel?
    @Published var savedPodcasts: [TranscriptModel] = []  // All saved podcasts
    @Published var isProcessing = false
    @Published var errorMessage: String?
    @Published var googleDocsInfo: GoogleDocsContent?
    @Published var processingStatus: String = ""
    @Published var isDeepResearchEnabled: Bool = false
    @Published var deepResearchProgress: String = ""
    
    // MARK: - Enhanced Loading System
    @Published var contentReferences: [ContentReference] = []
    @Published var currentProgress: Double = 0.0
    @Published var currentLoadingPhase: String = ""
    
    private var progressTimer: Timer?
    private var loadingStartTime: Date?
    @AppStorage("healthKitEnabled") private var healthKitEnabled: Bool = false
    @AppStorage("devMode") private var devMode: Bool = false
    @AppStorage("mockAPICalls") private var mockAPICalls: Bool = false
    @AppStorage("generationType") private var generationTypeRaw: String = GenerationType.goodListener.rawValue
    @AppStorage("deepResearchMode") var deepResearchMode: Bool = false
    
    private var generationType: GenerationType {
        GenerationType(rawValue: generationTypeRaw) ?? .goodListener
    }
    
    private let textToSpeechService: TextToSpeechService
    private let elevenLabsService: ElevenLabsService
    private var cancellables = Set<AnyCancellable>()
    
    // MARK: - Persistence
    private static let podcastsKey = "saved_podcasts"
    
    private var podcastsFileURL: URL {
        let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentsDirectory.appendingPathComponent("podcasts.json")
    }
    
    // Sample audio URL for development
    private var sampleAudioURL: URL? {
        // Create a temporary URL for sample audio
        let tempDir = FileManager.default.temporaryDirectory
        let sampleURL = tempDir.appendingPathComponent("sample_reflection.m4a")
        
        // Generate a simple audio file if it doesn't exist
        if !FileManager.default.fileExists(atPath: sampleURL.path) {
            generateSampleAudioFile(at: sampleURL)
        }
        
        return sampleURL
    }
    
    init(
        textToSpeechService: TextToSpeechService,
        elevenLabsService: ElevenLabsService = .shared
    ) {
        self.textToSpeechService = textToSpeechService
        self.elevenLabsService = elevenLabsService
        
        // Load saved podcasts on init
        loadSavedPodcasts()
    }
    
    // MARK: - Podcast Persistence Methods
    
    func savePodcast(_ podcast: TranscriptModel) {
        // Add to saved podcasts if not already there
        if !savedPodcasts.contains(where: { $0.id == podcast.id }) {
            savedPodcasts.insert(podcast, at: 0) // Add to beginning (most recent first)
        } else {
            // Update existing podcast
            if let index = savedPodcasts.firstIndex(where: { $0.id == podcast.id }) {
                savedPodcasts[index] = podcast
            }
        }
        
        // Persist to disk
        savePodcastsToDisk()
        print("💾 Podcast saved. Total saved: \(savedPodcasts.count)")
    }
    
    func deletePodcast(_ podcast: TranscriptModel) {
        savedPodcasts.removeAll { $0.id == podcast.id }
        
        // Delete audio file if exists
        if let audioURL = podcast.audioFileURL {
            try? FileManager.default.removeItem(at: audioURL)
        }
        
        savePodcastsToDisk()
        print("🗑️ Podcast deleted. Total saved: \(savedPodcasts.count)")
    }
    
    private func savePodcastsToDisk() {
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(savedPodcasts)
            try data.write(to: podcastsFileURL)
            print("💾 Podcasts saved to: \(podcastsFileURL.path)")
        } catch {
            print("❌ Failed to save podcasts: \(error.localizedDescription)")
        }
    }
    
    private func loadSavedPodcasts() {
        guard FileManager.default.fileExists(atPath: podcastsFileURL.path) else {
            print("📂 No saved podcasts file found")
            return
        }
        
        do {
            let data = try Data(contentsOf: podcastsFileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            savedPodcasts = try decoder.decode([TranscriptModel].self, from: data)
            
            // Set the most recent podcast as the current transcript
            if let mostRecent = savedPodcasts.first {
                transcript = mostRecent
            }
            
            print("📂 Loaded \(savedPodcasts.count) saved podcasts")
        } catch {
            print("❌ Failed to load podcasts: \(error.localizedDescription)")
        }
        
        // Also fetch from backend
        fetchBackendPodcasts()
    }
    
    // MARK: - Backend Podcast Fetching
    
    /// Fetch podcast episodes from the Retrospect backend and merge with local podcasts.
    func fetchBackendPodcasts() {
        guard RetrospectAPIClient.shared.isAuthenticated else { return }
        
        Task {
            do {
                let episodes = try await RetrospectAPIClient.shared.fetchPodcasts()
                let backendTranscripts = episodes.map { $0.toTranscriptModel() }
                
                await MainActor.run {
                    // Merge: add backend podcasts that aren't already in saved list
                    for transcript in backendTranscripts {
                        if !savedPodcasts.contains(where: { $0.id == transcript.id }) {
                            savedPodcasts.append(transcript)
                        }
                    }
                    // Re-sort by date (newest first)
                    savedPodcasts.sort { $0.createdAt > $1.createdAt }
                    
                    // Update current transcript if none set
                    if self.transcript == nil, let mostRecent = savedPodcasts.first {
                        self.transcript = mostRecent
                    }
                    
                    print("Fetched \(episodes.count) backend episodes, total: \(savedPodcasts.count)")
                }
            } catch {
                print("Backend podcast fetch failed: \(error.localizedDescription)")
            }
        }
    }
    
    func generateTranscript(
        text: String,
        goals: [String],
        generationSource: PodcastGenerationSource = .manualJournal
    ) {
        print("📝 Starting transcript generation...")
        print("Input text: \(text)")
        print("Goals: \(goals)")
        print("Dev mode: \(devMode), Mock API Calls: \(mockAPICalls)")
        
        isProcessing = true
        errorMessage = nil  // Reset error message
        
        // Initialize enhanced loading system
        initializeContentReferences(text: text, goals: goals, generationSource: generationSource)
        startRealisticProgress()
        
        processingStatus = "Starting generation..."
        
        // Use sample data only if BOTH dev mode AND mock API calls are enabled
        if devMode && mockAPICalls {
            print("🔧 Mock API Calls enabled: Using sample data (no real API calls)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self = self else { return }
                var sampleTranscript = TranscriptModel.sample
                sampleTranscript.audioFileURL = self.sampleAudioURL
                                        self.transcript = sampleTranscript
                        self.completeProgress()
                        self.isProcessing = false
                        self.processingStatus = ""
                print("✅ Mock transcript generated successfully")
            }
            return
        }
        
        print("🚀 Making real API calls to generate podcast...")

        // Agent path: upload reflection to Supabase, then trigger Cook A/B/C pipeline
        if RetrospectAPIClient.shared.isAuthenticated {
            DispatchQueue.main.async { self.processingStatus = "Uploading your reflection..." }
            generateWithAgent(reflectionText: text, goals: goals)
        } else {
            // Signed out: nothing is generated, and nothing leaves the phone. (The old fallback sent the
            // reflection, Google Docs text and the health summary to OpenAI; removed with OpenAIService, A1.)
            DispatchQueue.main.async {
                self.errorMessage = "Please sign in to make a podcast."
                self.progressTimer?.invalidate()
                self.isProcessing = false
                self.processingStatus = ""
            }
        }
    }
    
    // MARK: - Agent Generation

    private func generateWithAgent(reflectionText: String, goals: [String]) {
        Task {
            // Fire-and-forget: raw content is inserted into Supabase before ingest runs,
            // so Cook B can find it even if we don't wait for ingest to complete.
            Task {
                do {
                    try await RetrospectAPIClient.shared.uploadContent(
                        contentType: "journal_entry",
                        content: reflectionText,
                        contentDate: Date(),
                        metadata: [
                            "source": "ios_manual_reflection",
                            "goals": goals.joined(separator: ", ")
                        ]
                    )
                    print("✅ Reflection uploaded to Supabase")
                } catch {
                    print("⚠️ Reflection upload failed (agent continues): \(error)")
                }
            }

            await MainActor.run {
                self.processingStatus = "Agent is crafting your podcast..."
            }

            do {
                let episode = try await RetrospectAPIClient.shared.generatePodcast(daysSince: 14)
                var model = episode.toTranscriptModel()

                // AVAudioPlayer requires a local file; download remote audio before playback
                if let remoteURLString = episode.audioUrl,
                   let remoteURL = URL(string: remoteURLString),
                   remoteURL.scheme != "file" {
                    await MainActor.run { self.processingStatus = "Downloading audio..." }
                    if let localURL = await downloadAudioToLocal(from: remoteURL, id: episode.id) {
                        model.audioFileURL = localURL
                    }
                }

                await MainActor.run {
                    self.transcript = model
                    self.savePodcast(model)
                    self.completeProgress()
                    self.isProcessing = false
                    self.processingStatus = ""
                    HapticManager.shared.playGenerationComplete()
                    print("✅ Agent podcast ready: \(episode.title)")
                }
            } catch {
                await MainActor.run {
                    print("❌ Agent generation failed: \(error)")
                    HapticManager.shared.playErrorNotification()
                    self.errorMessage = "Podcast generation failed: \(error.localizedDescription)"
                    self.isProcessing = false
                    self.processingStatus = ""
                }
            }
        }
    }

    private func downloadAudioToLocal(from remoteURL: URL, id: String) async -> URL? {
        do {
            let (tempURL, _) = try await URLSession.shared.download(from: remoteURL)
            let localURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("podcast_\(id).mp3")
            try? FileManager.default.removeItem(at: localURL)
            try FileManager.default.moveItem(at: tempURL, to: localURL)
            print("✅ Audio downloaded to \(localURL.lastPathComponent)")
            return localURL
        } catch {
            print("⚠️ Audio download failed: \(error)")
            return nil
        }
    }

    private func processTranscriptWithSpeech(text: String, goals: [String], transcript: String) {
        print("📝 Transcript processed. Length: \(transcript.count) characters")
        
        // Extract mood from transcript with more robust handling
        let mood = transcript.components(separatedBy: "\nMOOD:")
            .last?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()  // Ensure lowercase to match PodcastMood enum
        
        print("🎭 Extracted mood: \(mood ?? "nil")")
        
        // Validate mood is one of the expected values
        let validMoods = ["positive", "neutral", "reflective", "energetic", "calm", "mysterious", "happy", "melancholic"]
        let finalMood = mood.flatMap { validMoods.contains($0) ? $0 : nil }
        
        if finalMood == nil {
            print("⚠️ Invalid or missing mood value: \(mood ?? "nil"). Defaulting to neutral.")
        }
        
        // Remove the MOOD line from the transcript
        let cleanTranscript = transcript.components(separatedBy: "\nMOOD:").first ?? transcript
        
        // Convert GoogleDocsContent to GoogleDocsInfo for storage
        let docsInfo: GoogleDocsInfo? = self.googleDocsInfo.map { docsContent in
            GoogleDocsInfo(
                includedDocuments: docsContent.includedDocuments,
                failedDocuments: docsContent.failedDocuments,
                totalCharacters: docsContent.totalCharacters
            )
        }
        
        // Create transcript without audio first
        self.transcript = TranscriptModel(
            originalText: text,
            goals: goals,
            processedTranscript: cleanTranscript,
            audioFileURL: nil,
            mood: finalMood ?? "neutral",
            generationType: generationType,
            googleDocsInfo: docsInfo
        )
        
        // Debug logging
        print("🔍 DEBUG: Transcript stored successfully")
        print("🔍 DEBUG: processedTranscript length: \(cleanTranscript.count)")
        print("🔍 DEBUG: First 100 chars: \(String(cleanTranscript.prefix(100)))")
        
        // Skip audio generation if mock mode is on
        if devMode && mockAPICalls {
            print("🔧 Mock mode: Skipping audio generation")
            DispatchQueue.main.async {
                HapticManager.shared.playGenerationComplete()
                self.completeProgress()
                self.isProcessing = false
                self.processingStatus = ""
            }
            return
        }
        
        // Convert markdown to plain text for audio
        let plainText = convertToPlainText(cleanTranscript)
        print("🔊 Plain text for TTS: \(plainText.prefix(200))...")
        
        // In dev mode: Use Apple TTS to save ElevenLabs credits
        // In production: Use ElevenLabs for scheduled podcasts
        if devMode {
            print("🍎 Dev Mode: Using Apple TTS (saving ElevenLabs credits)")
            DispatchQueue.main.async {
                self.processingStatus = "Generating audio with Apple TTS..."
            }
            
            // Use Apple TTS directly in dev mode
            textToSpeechService.convertToSpeech(text: plainText) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    
                    switch result {
                    case .success(let audioURL):
                        print("✅ Apple TTS audio generated successfully: \(audioURL.path)")
                        self.transcript?.audioFileURL = audioURL
                        
                        // Save the podcast to persistence
                        if let podcast = self.transcript {
                            self.savePodcast(podcast)
                        }
                        
                        HapticManager.shared.playGenerationComplete()
                        
                    case .failure(let error):
                        print("❌ Apple TTS failed: \(error.localizedDescription)")
                        print("⚠️ Transcript available without audio")
                        
                        // Still save the podcast (without audio)
                        if let podcast = self.transcript {
                            self.savePodcast(podcast)
                        }
                        
                        HapticManager.shared.playWarningNotification()
                    }
                    
                    self.completeProgress()
                    self.isProcessing = false
                    self.processingStatus = ""
                }
            }
        } else {
            // Production mode: Use ElevenLabs first, fallback to Apple TTS
            print("🔊 Production Mode: Starting audio generation with ElevenLabs...")
            DispatchQueue.main.async {
                self.processingStatus = "Generating audio with ElevenLabs..."
            }
            
            // Try ElevenLabs first
            elevenLabsService.generateSpeech(from: plainText) { [weak self] result in
                guard let self = self else { return }
                
                switch result {
                case .success(let audioURL):
                    DispatchQueue.main.async {
                        print("✅ ElevenLabs audio generated successfully: \(audioURL.path)")
                        self.transcript?.audioFileURL = audioURL
                        
                        // Save the podcast to persistence
                        if let podcast = self.transcript {
                            self.savePodcast(podcast)
                        }
                        
                        HapticManager.shared.playGenerationComplete()
                        self.completeProgress()
                        self.isProcessing = false
                        self.processingStatus = ""
                    }
                    
                case .failure(let error):
                    print("❌ ElevenLabs failed: \(error.localizedDescription)")
                    print("🔄 Falling back to Apple Text-to-Speech...")
                    
                    DispatchQueue.main.async {
                        self.processingStatus = "Falling back to Apple TTS..."
                    }
                    
                    // Fallback to Apple's TTS
                    self.textToSpeechService.convertToSpeech(text: plainText) { [weak self] fallbackResult in
                        DispatchQueue.main.async {
                            guard let self = self else { return }
                            
                            switch fallbackResult {
                            case .success(let audioURL):
                                print("✅ Apple TTS audio generated successfully: \(audioURL.path)")
                                self.transcript?.audioFileURL = audioURL
                                
                                // Save the podcast to persistence
                                if let podcast = self.transcript {
                                    self.savePodcast(podcast)
                                }
                                
                                HapticManager.shared.playGenerationComplete()
                                
                            case .failure(let fallbackError):
                                print("❌ Apple TTS also failed: \(fallbackError.localizedDescription)")
                                print("⚠️ Transcript available without audio")
                                
                                // Still save the podcast (without audio)
                                if let podcast = self.transcript {
                                    self.savePodcast(podcast)
                                }
                                
                                HapticManager.shared.playWarningNotification()
                            }
                            
                            self.completeProgress()
                            self.isProcessing = false
                            self.processingStatus = ""
                        }
                    }
                }
            }
        }
    }
    
    // Convert markdown transcript to plain text for audio
    private func convertToPlainText(_ markdown: String) -> String {
        var plainText = markdown
        
        // Remove markdown headers (including any #)
        plainText = plainText.replacingOccurrences(of: #"(?m)^#+\s*.*$"#, with: "", options: .regularExpression)
        
        // Remove emoji characters
        plainText = plainText.replacingOccurrences(of: #"[\u{1F300}-\u{1F9FF}]"#, with: "", options: .regularExpression)
        
        // Remove bullet points and any markdown list formatting
        plainText = plainText.replacingOccurrences(of: #"(?m)^\s*[-*•]\s+"#, with: "", options: .regularExpression)
        plainText = plainText.replacingOccurrences(of: #"\n\s*[-*•]\s+"#, with: "\n", options: .regularExpression)
        
        // Remove any remaining markdown formatting
        plainText = plainText.replacingOccurrences(of: #"[_*`]+"#, with: "", options: .regularExpression)
        plainText = plainText.replacingOccurrences(of: #"\[\^?\d*\]"#, with: "", options: .regularExpression)
        plainText = plainText.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        
        // Fix common formatting issues
        plainText = plainText.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)  // Normalize whitespace
        plainText = plainText.replacingOccurrences(of: #"\s*\n\s*"#, with: "\n", options: .regularExpression)  // Clean line breaks
        plainText = plainText.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)  // Limit consecutive newlines
        
        // Fix common speech artifacts
        plainText = plainText.replacingOccurrences(of: "'", with: "'")  // Smart quotes
        plainText = plainText.replacingOccurrences(of: #"""#, with: "\"")  // Opening smart quote
        plainText = plainText.replacingOccurrences(of: #"""#, with: "\"")  // Closing smart quote
        plainText = plainText.replacingOccurrences(of: "...", with: ".")  // Replace ellipsis
        plainText = plainText.replacingOccurrences(of: "--", with: "—")  // Em dash
        
        // Remove any remaining special characters that might affect speech
        plainText = plainText.replacingOccurrences(of: #"[|<>{}\\]"#, with: "", options: .regularExpression)
        
        // Trim whitespace and ensure proper spacing
        plainText = plainText.trimmingCharacters(in: .whitespacesAndNewlines)
        
        // Add a period at the end if missing (helps with speech pacing)
        if !plainText.hasSuffix(".") && !plainText.hasSuffix("!") && !plainText.hasSuffix("?") {
            plainText += "."
        }
        
        return plainText
    }
    
    // New method for manual speech generation
    func generateSpeechForTranscript() {
        guard let transcript = transcript?.processedTranscript else {
            errorMessage = "No transcript available to generate speech."
            return
        }
        
        print("🔊 Processing transcript for speech. Length: \(transcript.count) characters")
        
        TextToSpeechService.shared.convertToSpeech(text: transcript) { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case .success(let audioURL):
                    print("✅ Audio URL generated: \(audioURL)")
                    // Update the transcript with the new audio URL
                    self?.transcript?.audioFileURL = audioURL
                case .failure(let error):
                    print("❌ Text-to-Speech Error: \(error)")
                    self?.errorMessage = "Could not convert transcript to speech: \(error.localizedDescription)"
                }
            }
        }
    }
    
    func generateSpeechWithElevenLabs(transcript: String) {
        isProcessing = true
        errorMessage = nil
        
        // Use sample audio only if BOTH dev mode AND mock API calls are enabled
        if devMode && mockAPICalls {
            print("🔧 Mock API Calls enabled: Using sample audio (no ElevenLabs call)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self = self else { return }
                if let audioURL = self.sampleAudioURL {
                    self.transcript?.audioFileURL = audioURL
                }
                self.isProcessing = false
            }
            return
        }
        
        print("🔊 Making real ElevenLabs API call for speech synthesis...")
        
        // Convert markdown to plain text for audio
        let plainText = convertToPlainText(transcript)
        
        elevenLabsService.generateSpeech(from: plainText) { [weak self] result in
            DispatchQueue.main.async {
                self?.isProcessing = false
                
                switch result {
                case .success(let audioURL):
                    // Update the existing transcript with the new audio URL
                    self?.transcript?.audioFileURL = audioURL
                    
                    // Optional: Automatically play the generated audio
                    do {
                        let audioPlayer = try AVAudioPlayer(contentsOf: audioURL)
                        audioPlayer.play()
                    } catch {
                        self?.errorMessage = "Generated audio, but couldn't play: \(error.localizedDescription)"
                    }
                case .failure(let error):
                    self?.errorMessage = "Audio generation failed: \(error.localizedDescription)"
                }
            }
        }
    }
    
    // Generate a simple audio file for development
    private func generateSampleAudioFile(at url: URL) {
        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playAndRecord, mode: .default)
            try audioSession.setActive(true)
            
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 44100.0,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]
            
            let audioRecorder = try AVAudioRecorder(url: url, settings: settings)
            audioRecorder.record(forDuration: 3.0) // Create a 3-second silent file
            audioRecorder.stop()
            
        } catch {
            print("Failed to create sample audio file: \(error)")
        }
    }
    
    // MARK: - Enhanced Loading System Methods
    
    private func initializeContentReferences(
        text: String,
        goals: [String],
        generationSource: PodcastGenerationSource = .manualJournal
    ) {
        contentReferences = []
        currentProgress = 0.0
        loadingStartTime = Date()
        
        // Add user text reference
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            contentReferences.append(ContentReference(
                type: .userText,
                name: "Your Reflections",
                isIncluded: true
            ))
        }
        
        // Add goals reference
        if !goals.isEmpty {
            let goalText = goals.count == 1 ? "1 Goal" : "\(goals.count) Goals"
            contentReferences.append(ContentReference(
                type: .goals,
                name: goalText,
                isIncluded: true
            ))
        }

        if OnboardingContextManager.persistedPromptContext(fullAnswers: generationSource == .onboardingFirstEpisode) != nil {
            contentReferences.append(ContentReference(
                type: .onboarding,
                name: generationSource == .onboardingFirstEpisode ? "Onboarding Profile" : "User Context",
                isIncluded: true
            ))
        }
        
        // Add health data reference (will be updated when fetched)
        if healthKitEnabled {
            contentReferences.append(ContentReference(
                type: .healthData,
                name: "Health Data",
                isIncluded: false // Will be updated when fetched
            ))
        }
    }
    
    private func addDocumentReference(_ documentName: String, isIncluded: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.contentReferences.append(ContentReference(
                type: .document(documentName),
                name: documentName,
                isIncluded: isIncluded
            ))
        }
    }
    
    private func startRealisticProgress() {
        progressTimer?.invalidate()
        currentProgress = 0.0
        currentLoadingPhase = "Initializing..."
        
        // Start with a realistic progress curve
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            guard let self = self, self.isProcessing else {
                self?.progressTimer?.invalidate()
                return
            }
            
            let elapsed = Date().timeIntervalSince(self.loadingStartTime ?? Date())
            
            // Realistic progress curve that accelerates then slows down near the end
            let targetProgress = self.calculateRealisticProgress(elapsed: elapsed)
            
            DispatchQueue.main.async {
                withAnimation(.easeInOut(duration: 0.3)) {
                    self.currentProgress = min(targetProgress, 0.95) // Never complete until API finishes
                    self.updateLoadingPhase(progress: self.currentProgress)
                }
            }
        }
    }
    
    private func calculateRealisticProgress(elapsed: TimeInterval) -> Double {
        // More realistic progress curve that hangs less at the end
        let baseProgress = 1 - exp(-elapsed / 12.0) // Exponential approach to 1
        
        // Add some variability and realistic pacing
        switch elapsed {
        case 0..<2: return baseProgress * 0.15 // Quick start: 0-15%
        case 2..<8: return 0.15 + (baseProgress - 0.15) * 0.5 // Steady progress: 15-65%
        case 8..<15: return 0.65 + (baseProgress - 0.65) * 0.25 // Slower: 65-85%
        default: return min(0.9, 0.85 + (baseProgress - 0.85) * 0.1) // Hang at 85-90%
        }
    }
    
    private func updateLoadingPhase(progress: Double) {
        switch progress {
        case 0..<0.2:
            currentLoadingPhase = "Analyzing your reflections..."
        case 0.2..<0.4:
            currentLoadingPhase = "Gathering insights..."
        case 0.4..<0.7:
            currentLoadingPhase = "Crafting your personalized podcast..."
        case 0.7..<0.9:
            currentLoadingPhase = "Generating audio content..."
        default:
            currentLoadingPhase = "Finalizing your reflection..."
        }
    }
    
    private func completeProgress() {
        progressTimer?.invalidate()
        DispatchQueue.main.async { [weak self] in
            withAnimation(.easeOut(duration: 0.8)) {
                self?.currentProgress = 1.0
                self?.currentLoadingPhase = "Complete!"
            }
        }
    }
}
