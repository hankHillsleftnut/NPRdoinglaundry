/* Retrospect site settings. This is the only place to change them.

   APP_STORE_URL  Leave empty until the App Store listing exists. While it is
                  empty the Download button says "Coming to the App Store" and
                  leads people to the waitlist. Paste the listing link here
                  (https://apps.apple.com/app/id...) and Download links to it.
   API_BASE       The Retrospect server. The waitlist and the code check go here.
                  If this changes, change connect-src in vercel.json to match,
                  or the browser will block the calls.
   CONTACT_EMAIL  Shown on the support page. */
window.RETRO_SITE = Object.freeze({
  APP_STORE_URL: "",
  API_BASE: "https://retrospect-api.onrender.com",
  CONTACT_EMAIL: "shaurya.narang85@gmail.com"
});
