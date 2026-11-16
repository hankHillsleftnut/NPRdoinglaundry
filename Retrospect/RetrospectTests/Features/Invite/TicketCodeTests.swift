@testable import Retrospect
import Testing

/// C41.4: what the code tiles accept (8 or 13 characters, F161), and how a code reads aloud.
struct TicketCodeTests {
    @Test("typing 7kq2-m9xd-4rta-b fills the tiles as 7KQ2M9XD4RTAB")
    func typed() {
        #expect(TicketCode.tiles(from: "7kq2-m9xd-4rta-b") == "7KQ2M9XD4RTAB")
    }

    @Test("O reads as 0, I and L as 1, and nothing else gets in")
    func alphabet() {
        #expect(TicketCode.tiles(from: "oil") == "011")
        #expect(TicketCode.tiles(from: "u!? ") == "")
        #expect(TicketCode.tiles(from: "7KQ2M9XD4RTABEXTRA") == "7KQ2M9XD4RTAB")
    }

    @Test("a pasted code with dashes and spaces fills all 13 tiles")
    func pasted() {
        #expect(TicketCode.tiles(from: " 7KQ2 - M9XD - 4RTA - B ").count == TicketCode.longLength)
    }

    @Test("an older code groups 4 4 4 1, a new one 4 4, and both are spelled out for VoiceOver")
    func grouping() {
        #expect(TicketCode.groups(of: "7KQ2M9XD4RTAB") == ["7KQ2", "M9XD", "4RTA", "B"])
        #expect(TicketCode.groups(of: "7KQ2M9XD") == ["7KQ2", "M9XD"])
        #expect(TicketCode.groups(of: "7KQ") == ["7KQ", ""])
        #expect(TicketCode.groups(of: "7KQ2M9XD4") == ["7KQ2", "M9XD", "4", ""])
        #expect(TicketCode.spelled("7KQ") == "7 K Q")
    }

    @Test("the row shows 8 tiles until a ninth character is there, then 13")
    func slots() {
        for count in 0 ... 8 {
            #expect(TicketCode.slots(for: count) == 8, "\(count)")
        }
        for count in 9 ... 13 {
            #expect(TicketCode.slots(for: count) == 13, "\(count)")
        }
        #expect(TicketCode.groupSizes(slots: 8) == [4, 4])
        #expect(TicketCode.groupSizes(slots: 13) == [4, 4, 4, 1])
    }

    @Test("only 8 or 13 characters can be a whole code")
    func whole() {
        #expect(TicketCode.isWhole("7KQ2M9XD"))
        #expect(TicketCode.isWhole("7KQ2M9XD4RTAB"))
        for count in [0, 1, 7, 9, 12] {
            #expect(!TicketCode.isWhole(String("7KQ2M9XD4RTAB".prefix(count))), "\(count)")
        }
    }

    @Test("VoiceOver hears how far along the code is: of 8, and of 13 once it is an older code")
    func progress() {
        #expect(TicketCode.progressLabel("") == "invitation code, 0 of 8 characters")
        #expect(TicketCode.progressLabel("7KQ") == "invitation code, 3 of 8 characters")
        #expect(TicketCode.progressLabel("7KQ2M9XD") == "invitation code, 8 of 8 characters")
        #expect(TicketCode.progressLabel("7KQ2M9XD4") == "invitation code, 9 of 13 characters")
        #expect(TicketCode.progressLabel("7KQ2M9XD4RTAB") == "invitation code, 13 of 13 characters")
    }

    @Test("a ticket's date and serial read as printed")
    func face() {
        #expect(TicketText.date("2026-10-19") == "19 oct 2026")
        #expect(TicketText.date("nonsense") == "nonsense")
        #expect(TicketText.serial(412) == "no. 0412")
        #expect(TicketText.serial(12345) == "no. 12345")
    }
}
