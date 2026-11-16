import { Router, type Request, type Response } from 'express';
import { z } from 'zod';
import { DoorError, sendError } from '../doors/errors.js';
import type { Limiter } from '../doors/limits.js';
import type { DoorLogLine } from '../utils/log.js';
import { addressKey, type InviteAttempts } from './attempts.js';
import { createHash, randomBytes } from 'node:crypto';
import { displayCode, hashCode, inviteLink, normaliseCode } from './codes.js';
import { toFace, TicketFace } from './doors.js';
import type { InviteStore } from './store.js';

/**
 * The public side of invites (BE0.12 and BE2.0a, contract 00 §4 and 01 §2.1), no token:
 *   POST /public/waitlist                     the website's form; always { received: true }
 *   GET  /i/:code                             the link page (60 per 10 minutes per address; over it, the neutral page)
 *   GET  /public/invites/:code                the preview: the ticket's face for a live code, nothing otherwise (30 a minute per address)
 *   GET  /.well-known/apple-app-site-association   so /i/* opens the app
 *
 * Nothing here says whether an email is known or a code is valid: the form
 * answers the same either way, the link page shows the inviter's first name
 * only for a live code, otherwise the same neutral page, and the preview
 * answers the same { live: false } for a used, revoked, expired, unknown or
 * malformed code. No cookies. Never log an email, a code or a link.
 *
 * Wrong codes are counted over a day (change 51, attempts.ts). When the total
 * for everyone is spent, or this address has spent its own, the link page and
 * the preview answer exactly as for a code that isn't live, without looking
 * it up: the same page, the same body, never an error.
 */
export interface PublicInviteDeps {
  invites: InviteStore;
  limiter: Limiter;
  /** Wrong codes over a day; the one counter the signed-in doors share (attempts.ts). */
  attempts: InviteAttempts;
  now: () => number;
  log: { door(line: DoorLogLine): void };
  reportBug: (err: unknown, where: string) => void;
  /** Step 2's "join the beta" (the TestFlight public link, later the App Store); plain words when null. */
  appUrl: string | null;
  /** INVITE_BASE_URL: the link the page's copy button copies and the banner hands the app. */
  baseUrl?: string | null;
  /** INVITE_APP_STORE_ID: the Smart App Banner, once the app is on the App Store; no banner when null. */
  appStoreId?: string | null;
  /** APPLE_TEAM_ID and the app's bundle id; the association file is absent without a team id. */
  teamId: string;
  bundleId: string;
}

const PublicWaitlistBody = z.object({
  email: z.string().email().max(320),
  name: z.string().max(100).nullable().optional(),
  reason: z.string().max(280).nullable().optional(),
  /** A honeypot: people never see it, so anything in it is a bot. */
  website: z.string().max(200).optional(),
}).strict();

/** Contract 01 §2.1: the preview's answer; the 01 fixtures are checked against it. */
export const PreviewResponse = z.union([
  z.object({ live: z.literal(true), face: TicketFace }).strict(),
  z.object({ live: z.literal(false), face: z.null() }).strict(),
]);
export type PreviewResponse = z.infer<typeof PreviewResponse>;

const escapeHtml = (s: string) => s.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]!));

/**
 * The copy button's whole script (F255): copies the link it carries, then says "copied". It never reads the
 * code from the page, so it is the same bytes on every page and the CSP pins it by hash.
 */
export const COPY_SCRIPT = `document.querySelectorAll('[data-copy]').forEach(function(b){b.addEventListener('click',function(){var t=b.getAttribute('data-copy');function ok(){b.textContent='copied';setTimeout(function(){b.textContent='copy link'},1600)}if(navigator.clipboard&&navigator.clipboard.writeText){navigator.clipboard.writeText(t).then(ok,function(){})}})})`;
const COPY_SCRIPT_HASH = `'sha256-${createHash('sha256').update(COPY_SCRIPT).digest('base64')}'`;
/** The link page's own policy: its inline styles, the one script above, nothing else. */
export const LINK_PAGE_CSP = [
  "default-src 'none'", "style-src 'unsafe-inline'", `script-src ${COPY_SCRIPT_HASH}`, "img-src 'none'",
  "base-uri 'none'", "form-action 'none'", "frame-ancestors 'none'",
].join('; ');
/** TestFlight on the App Store (step 1). */
export const TESTFLIGHT_URL = 'https://apps.apple.com/app/testflight/id899247664';

/**
 * The link page (F255, option A). `from` is set only for a live code; the code is shown as typed into the
 * link, valid or not, so a live page and a neutral one differ only in the line that names the inviter.
 * A well-formed code gets the copy button and the three steps (TestFlight, the beta, "open retrospect"
 * through `retrospect://invite/<code>`); anything else asks for the code from the invite.
 * `appStoreId` adds the Smart App Banner (App Store later); `baseUrl` makes the link the button copies.
 */
export function linkPage(opts: {
  code: string | null; from: string | null; appUrl: string | null; baseUrl?: string | null; appStoreId?: string | null;
}): string {
  const title = opts.from ? `${opts.from} saved you a place on retrospect` : 'a place on retrospect';
  const code = opts.code;
  const link = code ? (opts.baseUrl ? inviteLink(opts.baseUrl, code) : `/i/${code}`) : null;
  const beta = opts.appUrl
    ? `<a class="step-link" href="${escapeHtml(opts.appUrl)}">join the retrospect beta</a>`
    : '<span class="step-title">join the retrospect beta</span><span class="step-note">from the testflight invite you were sent</span>';
  const steps = `<ol class="steps">
<li><span class="n">1</span><div><a class="step-link" href="${TESTFLIGHT_URL}">get testflight</a><span class="step-note">skip this if you have it</span></div></li>
<li><span class="n">2</span><div>${beta}</div></li>
<li><span class="n">3</span><div>${code
    ? `<a class="button" href="retrospect://invite/${escapeHtml(code)}">open retrospect</a><span class="step-note">tap this after it installs. your code goes in for you.</span>`
    : '<span class="step-title">open retrospect</span><span class="step-note">and enter the code from your invite</span>'}</div></li>
</ol>`;
  const ticket = code
    ? `<div class="ticket"><p class="label">your code</p><p class="code">${escapeHtml(displayCode(code))}</p>
<button class="copy" type="button" data-copy="${escapeHtml(link!)}">copy link</button></div>`
    : '';
  const banner = opts.appStoreId && /^\d{1,15}$/.test(opts.appStoreId)
    ? `<meta name="apple-itunes-app" content="app-id=${opts.appStoreId}${link && opts.baseUrl ? `, app-argument=${escapeHtml(link)}` : ''}">`
    : '';
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex"><meta name="referrer" content="no-referrer"><meta name="color-scheme" content="light dark">
${banner}<title>${escapeHtml(title)}</title>
<meta property="og:title" content="${escapeHtml(title)}"><meta property="og:site_name" content="retrospect">
<style>${LINK_PAGE_STYLE}</style>
</head><body><main>
<p class="lead">${escapeHtml(title)}.</p>
${ticket}
${steps}
<p class="foot">already have retrospect? go back to your messages and tap the link again. it opens the app now.</p>
</main>${code ? `<script>${COPY_SCRIPT}</script>` : ''}</body></html>`;
}

/** The app's tokens (design-system/tokens): canvas, raised, control, text primary/secondary/label, inverse, accent text. */
const LINK_PAGE_STYLE = `:root{--canvas:#F4F2EE;--raised:#F9F7F5;--control:#EAE7E3;--line:#EAE7E3;--text:#121212;--text2:#5F5D5B;--label:#696765;--inverse-bg:#121212;--inverse-text:#FBFAF8;--link:#165E8C}
@media (prefers-color-scheme:dark){:root{--canvas:#151412;--raised:#24221F;--control:#2E2C29;--line:#2E2C29;--text:#EDEAE4;--text2:#A9A59E;--label:#A9A59E;--inverse-bg:#F4F2EE;--inverse-text:#0F0E0D;--link:#7FCDFF}}
*{box-sizing:border-box}
body{margin:0;background:var(--canvas);color:var(--text);font:17px/1.45 -apple-system,BlinkMacSystemFont,system-ui,sans-serif;-webkit-text-size-adjust:100%}
main{max-width:420px;margin:0 auto;padding:72px 24px 48px}
.lead{font-size:28px;line-height:1.2;font-weight:600;letter-spacing:-.01em;margin:0 0 32px}
.ticket{background:var(--raised);border:1px solid var(--line);border-radius:20px;padding:20px;margin:0 0 32px;text-align:center}
.label{font:500 12px/1.3 ui-monospace,SFMono-Regular,Menlo,monospace;color:var(--label);text-transform:lowercase;margin:0 0 8px}
.code{font:600 26px/1.2 ui-monospace,SFMono-Regular,Menlo,monospace;letter-spacing:.08em;margin:0 0 16px;user-select:all;-webkit-user-select:all}
.copy{font:500 15px/1 -apple-system,system-ui,sans-serif;color:var(--text);background:var(--control);border:0;border-radius:999px;padding:12px 20px;min-height:44px;cursor:pointer}
.steps{list-style:none;margin:0 0 32px;padding:0}
.steps li{display:flex;gap:16px;align-items:flex-start;padding:16px 0;border-top:1px solid var(--line)}
.steps li:last-child{border-bottom:1px solid var(--line)}
.n{flex:0 0 28px;height:28px;border-radius:50%;background:var(--control);color:var(--text2);font:600 13px/28px ui-monospace,SFMono-Regular,Menlo,monospace;text-align:center}
.steps div{flex:1;min-width:0}
.step-link,.step-title{display:block;font-weight:600;color:var(--text);text-decoration:none}
a.step-link{color:var(--link)}
.step-note{display:block;font-size:15px;color:var(--text2);margin-top:2px}
.button{display:block;text-align:center;padding:14px 20px;min-height:48px;border-radius:999px;background:var(--inverse-bg);color:var(--inverse-text);text-decoration:none;font-weight:600}
.button+.step-note{margin-top:8px}
.foot{font-size:15px;color:var(--text2);margin:0}`;

export function createPublicInviteRouter(deps: PublicInviteDeps): Router {
  const router = Router();

  router.post('/public/waitlist', (req: Request, res: Response) => {
    const started = deps.now();
    const done = (status: number, code?: DoorLogLine['code']) =>
      deps.log.door({ door: 'waitlist.public', userId: null, status, ...(code ? { code } : {}), ms: deps.now() - started });
    void (async () => {
      const taken = deps.limiter.take(addressKey(req.ip), 'publicWaitlist', started);
      if (!taken.ok) throw new DoorError('rate_limited', { retryAfterSeconds: taken.retryAfterSeconds });
      const parsed = PublicWaitlistBody.safeParse(req.body ?? {});
      if (!parsed.success) throw new DoorError('invalid_request');
      // A bot filled the honeypot: the same answer, nothing stored.
      if (!parsed.data.website) {
        await deps.invites.joinPublicWaitlist({
          email: parsed.data.email, name: parsed.data.name ?? null, reason: parsed.data.reason ?? null, nowIso: new Date(started).toISOString(),
        });
      }
      res.status(200).json({ success: true, data: { received: true } });
      done(200);
    })().catch((err: unknown) => {
      if (!(err instanceof DoorError)) {
        try { deps.reportBug(err, 'waitlist.public'); } catch { /* the client still gets its envelope */ }
      }
      const sent = sendError(res, err);
      done(sent.status, sent.code);
    });
  });

  /** One lookup of a random hash, never found and never counted: over-cap answers take a lookup's time. */
  const evenTiming = async (): Promise<void> => {
    try {
      await deps.invites.face(hashCode(randomBytes(10).toString('hex')), new Date(deps.now()).toISOString());
    } catch { /* timing only */ }
  };

  router.get('/i/:code', (req: Request, res: Response) => {
    const code = normaliseCode(String(req.params.code ?? ''));
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader('Referrer-Policy', 'no-referrer');
    res.setHeader('Content-Security-Policy', LINK_PAGE_CSP);
    res.type('html');
    const page = (from: string | null) => linkPage({ code, from, appUrl: deps.appUrl, baseUrl: deps.baseUrl ?? null, appStoreId: deps.appStoreId ?? null });
    // Over the address limit the lookup is skipped and the neutral page is
    // served, never a 429: a visitor can't tell "too many" from "not live",
    // and a sweep of codes learns nothing.
    const taken = deps.limiter.take(addressKey(req.ip), 'invitePage', deps.now());
    if (!taken.ok) {
      res.status(200).send(page(null));
      return;
    }
    // A well-formed code is a guess until it turns out live. Over the day's
    // wrong-code caps: the neutral page too, and no lookup.
    const admit = code ? deps.attempts.address(addressKey(req.ip), deps.now()) : null;
    if (admit && !admit.ok) {
      // Review finding 7: over the cap, still do one lookup (of a random hash) so the answer takes as long as
      // a real one and the timing doesn't say "capped".
      void evenTiming().then(() => res.status(200).send(page(null)));
      return;
    }
    void (async () => {
      const face = code ? await deps.invites.face(hashCode(code), new Date(deps.now()).toISOString()) : { live: false as const };
      if (face.live && admit?.ok) admit.right();
      res.status(200).send(page(face.live ? face.face.from : null));
    })().catch((err: unknown) => {
      // Our failure, not a wrong guess.
      if (admit?.ok) admit.right();
      try { deps.reportBug(err, 'invites.page'); } catch { /* still answer */ }
      // A lookup failure looks like any other code: the neutral page.
      res.status(200).send(page(null));
    });
  });

  // The preview (BE2.0a): what the ticket's promise says before sign-in. The
  // lookup always runs, even for a string that can't be a code (its hash is
  // looked up and never found), so a sweep learns nothing from timing; every
  // non-live case is the identical body. Over the limit is the one error.
  // Over the day's wrong-code caps (everyone's total, or this address's own) a
  // well-formed code gets that same body with no lookup: a person can't tell
  // "too many wrong guesses today" from "not live", and a sweep learns nothing.
  router.get('/public/invites/:code', (req: Request, res: Response) => {
    const started = deps.now();
    const done = (status: number, code?: DoorLogLine['code']) =>
      deps.log.door({ door: 'invites.preview', userId: null, status, ...(code ? { code } : {}), ms: deps.now() - started });
    res.setHeader('Cache-Control', 'no-store');
    void (async () => {
      const taken = deps.limiter.take(addressKey(req.ip), 'invitePreview', started);
      if (!taken.ok) throw new DoorError('rate_limited', { retryAfterSeconds: taken.retryAfterSeconds });
      const raw = String(req.params.code ?? '');
      const code = normaliseCode(raw);
      const admit = code ? deps.attempts.address(addressKey(req.ip), started) : null;
      if (admit && !admit.ok) {
        await evenTiming(); // review finding 7
        res.status(200).json({ success: true, data: { live: false, face: null } satisfies PreviewResponse });
        done(200);
        return;
      }
      let face: Awaited<ReturnType<InviteStore['face']>>;
      try {
        face = await deps.invites.face(hashCode(code ?? raw.slice(0, 64)), new Date(started).toISOString());
      } catch (err) {
        // Our failure, not a wrong guess.
        if (admit?.ok) admit.right();
        throw err;
      }
      if (face.live && admit?.ok) admit.right();
      const data: PreviewResponse = face.live ? { live: true, face: toFace(face.face) } : { live: false, face: null };
      res.status(200).json({ success: true, data });
      done(200);
    })().catch((err: unknown) => {
      if (!(err instanceof DoorError)) {
        try { deps.reportBug(err, 'invites.preview'); } catch { /* the client still gets its envelope */ }
      }
      const sent = sendError(res, err);
      done(sent.status, sent.code);
    });
  });

  router.get('/.well-known/apple-app-site-association', (_req: Request, res: Response) => {
    if (!deps.teamId) {
      res.status(404).end();
      return;
    }
    res.type('application/json').send(JSON.stringify({
      applinks: { details: [{ appIDs: [`${deps.teamId}.${deps.bundleId}`], components: [{ '/': '/i/*', caseSensitive: false, comment: 'invite links' }] }] },
    }));
  });

  return router;
}
