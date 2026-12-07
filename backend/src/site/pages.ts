/**
 * The public site pages Google's OAuth consent screen links to (Branding: home page, privacy policy,
 * terms). Google needs them public, on the authorized domain, and readable without signing in, so they
 * sit outside every auth and rate limit, like /health. Plain static HTML: no script, no outside requests.
 * The privacy text states what the code does today (gmail.ts reads headers and the snippet, never the
 * body; disconnect.ts keeps what a source brought in until the person deletes it).
 */
import { Router, type Request, type Response } from 'express';

export const SITE_CSP = "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'";
export const CONTACT_EMAIL = 'shaurya.narang85@gmail.com';
export const UPDATED = '6 December 2026';

const STYLE = `body{font:17px/1.55 -apple-system,BlinkMacSystemFont,"Helvetica Neue",Arial,sans-serif;max-width:680px;margin:0 auto;padding:40px 20px;color:#1c1c1e;background:#fff}
h1{font-size:30px;margin:0 0 8px}h2{font-size:20px;margin:28px 0 8px}p,li{margin:0 0 10px}a{color:#0a58ca}
nav{margin:0 0 28px;font-size:15px}nav a{margin-right:16px}.muted{color:#6e6e73;font-size:15px}
@media (prefers-color-scheme:dark){body{background:#000;color:#f2f2f7}a{color:#6ea8fe}.muted{color:#98989d}}`;

function page(title: string, body: string): string {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">`
    + `<title>${title}</title><style>${STYLE}</style></head><body>`
    + `<nav><a href="/">Retrospect</a><a href="/privacy">Privacy</a><a href="/terms">Terms</a></nav>${body}</body></html>`;
}

export const HOME_PAGE = page('Retrospect', `<h1>Retrospect</h1>
<p>Retrospect is a personal reflection app for iPhone. With your permission it learns from the sources you connect, such as your calendar, documents and email, and turns them into a private timeline, summaries, reminders and short audio episodes about your own life.</p>
<p>Everything it makes is for you alone. You choose which sources to connect, and you can disconnect them or delete your data at any time.</p>
<p>Retrospect is in a private beta on TestFlight.</p>
<p class="muted">Questions: <a href="mailto:${CONTACT_EMAIL}">${CONTACT_EMAIL}</a></p>`);

export const PRIVACY_PAGE = page('Retrospect privacy policy', `<h1>Privacy policy</h1>
<p class="muted">Last updated ${UPDATED}</p>
<p>This policy explains what Retrospect collects, how it is used, and the choices you have.</p>
<h2>What we collect</h2>
<ul>
<li><strong>Your account:</strong> your email address and sign-in identifier from Sign in with Apple or Google.</li>
<li><strong>What you tell us:</strong> your onboarding answers, journal entries, and voice sessions (transcribed to text).</li>
<li><strong>Sources you connect:</strong> only the ones you choose, such as Google Calendar, Google Docs, Gmail, Apple Health, or files you upload.</li>
<li><strong>Diagnostics:</strong> error reports from our servers, and problem reports you choose to send from the app.</li>
</ul>
<h2>Google user data</h2>
<p>If you connect a Google account, Retrospect accesses only what you approve on Google's consent screen:</p>
<ul>
<li><strong>Gmail (read only):</strong> the sender, recipients, subject, date, labels and the short preview Gmail shows for each message. We do not read full message bodies or attachments, and we never send, change or delete your email. Promotions, social, updates, forums, spam and trash are skipped.</li>
<li><strong>Google Calendar (read only):</strong> your events.</li>
<li><strong>Google Docs and Drive (read only):</strong> the text of your documents.</li>
</ul>
<p>We use this data only to build your private timeline, summaries, reminders and episodes inside Retrospect, for you. We do not use it for advertising, we do not sell it, and we do not use it to train or improve AI or machine learning models.</p>
<p>Retrospect's use and transfer of information received from Google APIs to any other app will adhere to the <a href="https://developers.google.com/terms/api-services-user-data-policy">Google API Services User Data Policy</a>, including the Limited Use requirements.</p>
<h2>How we use your data</h2>
<p>Only to provide Retrospect's features to you: understanding your goals, people and plans, and writing summaries and episodes about them. To do that, relevant text is processed by AI providers that we use as service providers (such as OpenAI and Anthropic), under terms that do not let them train their models on it. Your data is hosted by our infrastructure providers (Render, Supabase and Amazon Web Services).</p>
<p>We do not sell your data or share it with anyone else, except where the law requires it.</p>
<h2>Who can see it</h2>
<p>Our team does not read your data, except with your explicit permission for support, to investigate abuse or security issues, or where the law requires it.</p>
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
<p>We will update this page when our practices change. Questions or requests: <a href="mailto:${CONTACT_EMAIL}">${CONTACT_EMAIL}</a>.</p>`);

export const TERMS_PAGE = page('Retrospect terms', `<h1>Terms of use</h1>
<p class="muted">Last updated ${UPDATED}</p>
<p>Retrospect is a private beta. By using it you agree to these terms.</p>
<ul>
<li>Use Retrospect only for yourself and only with accounts and data that are yours.</li>
<li>Retrospect's summaries and episodes are written by AI and can be wrong. They are not medical, legal, financial or professional advice.</li>
<li>The beta may change, break or stop at any time, and is provided as is, without warranties.</li>
<li>You can stop using Retrospect and delete your account at any time. Our <a href="/privacy">privacy policy</a> explains how your data is handled.</li>
</ul>
<p>Questions: <a href="mailto:${CONTACT_EMAIL}">${CONTACT_EMAIL}</a></p>`);

function send(html: string) {
  return (_req: Request, res: Response) => {
    res.setHeader('Content-Security-Policy', SITE_CSP);
    res.setHeader('Cache-Control', 'public, max-age=300');
    res.type('html').status(200).send(html);
  };
}

export function createSitePagesRouter(): Router {
  const router = Router();
  router.get('/', send(HOME_PAGE));
  router.get('/privacy', send(PRIVACY_PAGE));
  router.get('/terms', send(TERMS_PAGE));
  return router;
}
