// Firebase Web app configuration for the admin page.
//
// These are public identifiers, not secrets: Firestore rules decide what a
// signed-in caller may read or write. The web app has its own API key, which is
// different from the iOS one in GoogleService-Info.plist — that is expected.
//
// Remaining console steps (one time):
//   Authentication → Sign-in method → Google: Enable
//   Authentication → Settings → Authorized domains → add:
//     mj-a7-fasel.web.app
//     duomatch-bb--ai.firebaseapp.com
window.FIREBASE_CONFIG = {
  apiKey: 'AIzaSyB42I71jq5X803Htpz5UNJNHEN7r0_apCg',
  authDomain: 'duomatch-bb--ai.firebaseapp.com',
  databaseURL: 'https://duomatch-bb--ai-default-rtdb.firebaseio.com',
  projectId: 'duomatch-bb--ai',
  storageBucket: 'duomatch-bb--ai.firebasestorage.app',
  messagingSenderId: '910223855292',
  appId: '1:910223855292:web:8203ddd8c4ef71c1f0cab9',
  measurementId: 'G-B3FZLCK2ZR',
};
