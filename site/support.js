/* Support page: the contact address comes from config.js. */
(function () {
  'use strict';
  var mail = (window.RETRO_SITE || {}).CONTACT_EMAIL;
  var link = document.getElementById('contact-email');
  if (link && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(mail || '')) { link.href = 'mailto:' + mail; link.textContent = mail; }
})();
