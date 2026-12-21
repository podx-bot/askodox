// ASKODOX web push (iPhone home-screen app, owner 2026-12-14). CI fills the __FIREBASE_*__ values from the repo
// variables of the Firebase Web app; without them this worker does nothing. Served at askodox.com/firebase-messaging-sw.js.
// Payment alerts arrive as data-only messages (Android speaks them itself); a browser cannot speak from the
// background, so here every message becomes ONE written notification (Safari also requires that).
importScripts('https://www.gstatic.com/firebasejs/10.12.2/firebase-app-compat.js');
importScripts('https://www.gstatic.com/firebasejs/10.12.2/firebase-messaging-compat.js');

var ASKODOX_FIREBASE = {
  apiKey: '__FIREBASE_WEB_API_KEY__',
  appId: '__FIREBASE_WEB_APP_ID__',
  messagingSenderId: '__FIREBASE_SENDER_ID__',
  projectId: '__FIREBASE_PROJECT_ID__',
};

function askodoxWords(data) {
  var type = data.type || '';
  if (type === 'paymail') return { title: 'ASKODOX', body: 'బ్యాంక్ మెయిల్‌లో ఒక పేమెంట్ వచ్చింది. ASKODOX తెరవండి.' };
  return { title: data.title || 'ASKODOX', body: data.text || data.body || 'ASKODOX లో కొత్త సందేశం.' };
}

if (ASKODOX_FIREBASE.apiKey.indexOf('__') !== 0) {
  firebase.initializeApp(ASKODOX_FIREBASE);
  firebase.messaging().onBackgroundMessage(function (payload) {
    if (payload.notification) return; // Firebase shows these itself
    var data = payload.data || {};
    var words = askodoxWords(data);
    return self.registration.showNotification(words.title, {
      body: words.body,
      icon: '/app/icons/Icon-192.png',
      tag: data.event_id || data.id || undefined,
      data: { route: data.route || '' },
    });
  });
}

self.addEventListener('notificationclick', function (event) {
  event.notification.close();
  var route = (event.notification.data || {}).route || '';
  event.waitUntil(clients.openWindow('/app/' + (route ? '#' + route : '')));
});
