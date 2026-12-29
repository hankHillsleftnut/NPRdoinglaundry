/**
 * The public site pages Google's OAuth consent screen links to (Branding: home page, privacy policy,
 * terms). Google needs them public, on the authorized domain, and readable without signing in, so they
 * sit outside every auth (the global IP limiter still counts them, unlike /health; over it the answer is
 * its JSON 429). Plain static HTML: no script, no outside requests.
 * SITE_CONTACT_EMAIL sets the contact address (read per request, so a change needs no deploy of code);
 * GOOGLE_SITE_VERIFICATION, when set, puts Search Console's meta tag in the home page's head.
 * The privacy text states what the code does today (gmail.ts reads headers and the snippet, never the
 * body; disconnect.ts keeps what a source brought in until the person deletes it).
 */
import { Router, type Request, type Response } from 'express';

export const SITE_CSP = "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'";
export const DEFAULT_CONTACT_EMAIL = 'shaurya.narang85@gmail.com';
const SAFE_EMAIL = /^[^\s<>"'@]+@[^\s<>"'@]+\.[^\s<>"'@]+$/;
const SAFE_TOKEN = /^[A-Za-z0-9_-]{10,100}$/;

export function contactEmail(env: NodeJS.ProcessEnv = process.env): string {
  const value = env.SITE_CONTACT_EMAIL?.trim();
  return value && SAFE_EMAIL.test(value) ? value : DEFAULT_CONTACT_EMAIL;
}

/** Search Console's meta tag for the home page, or nothing when the env value is unset or not a token. */
export function verificationTag(env: NodeJS.ProcessEnv = process.env): string {
  const value = env.GOOGLE_SITE_VERIFICATION?.trim();
  return value && SAFE_TOKEN.test(value) ? `<meta name="google-site-verification" content="${value}">` : '';
}
export const UPDATED = '29 December 2026';

const STYLE = `body{font:17px/1.55 -apple-system,BlinkMacSystemFont,"Helvetica Neue",Arial,sans-serif;max-width:680px;margin:0 auto;padding:40px 20px;color:#1c1c1e;background:#fff}
h1{font-size:30px;margin:0 0 8px}h2{font-size:20px;margin:28px 0 8px}p,li{margin:0 0 10px}a{color:#0a58ca}
nav{margin:0 0 28px;font-size:15px}nav a{margin-right:16px}.muted{color:#6e6e73;font-size:15px}
@media (prefers-color-scheme:dark){body{background:#000;color:#f2f2f7}a{color:#6ea8fe}.muted{color:#98989d}}`;

function page(title: string, body: string, head = ''): string {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">${head}`
    + `<title>${title}</title><style>${STYLE}</style></head><body>`
    + `<nav><a href="/">Retrospect</a><a href="/privacy">Privacy</a><a href="/terms">Terms</a></nav>${body}</body></html>`;
}

export const homePage = (email: string, head = ''): string => page('Retrospect', `<h1>Retrospect</h1>
<p>Retrospect is a personal reflection app for iPhone. With your permission it learns from the sources you connect, such as your calendar, documents and email, and turns them into a private timeline, summaries, reminders and short audio episodes about your own life.</p>
<p>Everything it makes is for you alone. You choose which sources to connect, and you can disconnect them or delete your data at any time.</p>
<p>New people are let in with an invite code or from the waitlist.</p>
<p class="muted">Questions: <a href="mailto:${email}">${email}</a></p>`, head);

export const privacyPage = (email: string): string => page('Retrospect privacy policy', `<h1>Privacy policy</h1>
<p class="muted">Last updated ${UPDATED}</p>
<p>This policy explains what Retrospect collects, how it is used, and the choices you have.</p>
<h2>What we collect</h2>
<ul>
<li><strong>Your account:</strong> your email address and sign-in identifier from Sign in with Apple or Google.</li>
<li><strong>What you tell us:</strong> your onboarding answers, journal entries, and voice sessions (transcribed to text).</li>
<li><strong>Sources you connect:</strong> only the ones you choose, such as Google Calendar, Google Docs, Gmail, YouTube, Apple Health, or files you upload.</li>
<li><strong>The waitlist:</strong> your email address, if you ask to join.</li>
<li><strong>How the app is used:</strong> which pages and features you open, whether they worked, and when. Never what you wrote or said. We keep it for 90 days to see where people get stuck.</li>
<li><strong>Diagnostics and messages to us:</strong> error reports from our servers, problem reports you choose to send, and anything you write to us in the app.</li>
<li><strong>Your subscription, if you have one:</strong> which plan it is and when it renews or ends. Apple takes the payment. We never see your card.</li>
</ul>
<h2>Google user data</h2>
<p>If you connect a Google account, Retrospect accesses only what you approve on Google's consent screen:</p>
<ul>
<li><strong>Gmail (read only):</strong> the sender, recipients, subject, date, labels and the short preview Gmail shows for each message. We do not read full message bodies or attachments, and we never send, change or delete your email. Promotions, social, updates, forums, spam and trash are skipped.</li>
<li><strong>Google Calendar (read only):</strong> your events.</li>
<li><strong>Google Docs and Drive (read only):</strong> the text of your documents.</li>
<li><strong>YouTube (read only):</strong> your subscriptions, your playlists and the videos you liked.</li>
</ul>
<p>We use this data only to build your private timeline, summaries, reminders and episodes inside Retrospect, for you. We do not use it for advertising, we do not sell it, and we do not use it to train or improve AI or machine learning models.</p>
<p>Retrospect's use and transfer of information received from Google APIs to any other app will adhere to the <a href="https://developers.google.com/terms/api-services-user-data-policy">Google API Services User Data Policy</a>, including the Limited Use requirements.</p>
<h2>How we use your data</h2>
<p>Only to provide Retrospect's features to you: understanding your goals, people and plans, and writing summaries and episodes about them. To do that, relevant text is processed by AI providers that we use as service providers (such as OpenAI and Anthropic), under terms that do not let them train their models on it. Episodes and short spoken lines are turned into speech by ElevenLabs. Perplexity looks things up on the web, from questions drawn from what you tell Retrospect and the public handles you give. Supadata reads what is said in YouTube videos you save, from their links. The app asks for your agreement to these companies before you start. Server error reports go to Sentry. Your data is hosted by our infrastructure providers (Render, Supabase and Amazon Web Services).</p>
<p>We do not sell your data or share it with anyone else, except where the law requires it.</p>
<h2>Who can see it</h2>
<p>A small team may review your account, including what Retrospect learned about you, to fix problems. We look at content that came from Google services only with your permission, to investigate abuse or security issues, or where the law requires it.</p>
<h2>Security</h2>
<p>Data is encrypted in transit. Connected-account tokens are stored encrypted.</p>
<h2>Your choices</h2>
<ul>
<li><strong>Disconnect a source</strong> in the app to stop Retrospect reading it. What it already brought in stays in your Retrospect until you delete it.</li>
<li><strong>Delete a source's data</strong> or <strong>delete your account</strong> in the app to remove what we stored.</li>
<li>You can also remove Retrospect's Google access at any time at <a href="https://myaccount.google.com/permissions">myaccount.google.com/permissions</a>.</li>
</ul>
<h2>Children</h2>
<p>Retrospect is not meant for anyone under 18.</p>
<h2>Changes and contact</h2>
<p>We will update this page when our practices change. Questions or requests: <a href="mailto:${email}">${email}</a>.</p>`);

export const termsPage = (email: string): string => page('Retrospect terms', `<h1>Terms of use</h1>
<p class="muted">Last updated ${UPDATED}</p>
<p>By using Retrospect you agree to these terms.</p>
<ul>
<li>Use Retrospect only for yourself and only with accounts and data that are yours.</li>
<li>Retrospect's summaries and episodes are written by AI and can be wrong. They are not medical, legal, financial or professional advice.</li>
<li>Retrospect is not a crisis service. If you might be in danger, call your local emergency number. In the US you can call or text 988 at any time.</li>
<li>Retrospect may change, break or stop, and is provided as is, without warranties, as far as the law allows.</li>
<li>You can stop using Retrospect and delete your account at any time. Our <a href="/privacy">privacy policy</a> explains how your data is handled.</li>
</ul>
<h2>Subscriptions</h2>
<ul>
<li>If Retrospect offers a subscription, the app shows the price, how long it lasts and any free trial before you buy.</li>
<li>Payment is charged to your Apple Account when you confirm, or when a free trial ends.</li>
<li>It renews by itself, for the same price and length, unless you cancel at least 24 hours before the period ends.</li>
<li>Manage or cancel it in your iPhone's settings, under your name, then Subscriptions. Deleting the app or your account does not cancel it.</li>
<li>Apple handles refunds, at <a href="https://reportaproblem.apple.com">reportaproblem.apple.com</a>.</li>
</ul>
<p>Apple's <a href="https://www.apple.com/legal/internet-services/itunes/dev/stdeula/">standard licence agreement</a> also applies.</p>
<p>Questions: <a href="mailto:${email}">${email}</a></p>`);

function send(render: () => string) {
  return (_req: Request, res: Response) => {
    const html = render();
    res.setHeader('Content-Security-Policy', SITE_CSP);
    res.setHeader('Cache-Control', 'public, max-age=300');
    res.type('html').status(200).send(html);
  };
}

export function createSitePagesRouter(): Router {
  const router = Router();
  router.get('/', send(() => homePage(contactEmail(), verificationTag())));
  router.get('/privacy', send(() => privacyPage(contactEmail())));
  router.get('/terms', send(() => termsPage(contactEmail())));
  return router;
}
