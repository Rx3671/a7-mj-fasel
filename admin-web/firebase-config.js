// Fill these from Firebase Console → Project settings → Your apps → Web app.
//
// The API key and app id are public identifiers, not secrets: Firestore rules
// decide what a signed-in caller may do. What matters is that the Web app
// exists and that the hosting domain is authorised for Google sign-in.
//
// 1. Firebase Console → Project settings → Add app → Web (</>)
// 2. Copy the firebaseConfig object here.
// 3. Authentication → Sign-in method → enable Google.
// 4. Authentication → Settings → Authorized domains → add the hosting domains.
window.FIREBASE_CONFIG = {
  apiKey: 'AIzaSyA9KphNWu1RH0VPGypqeobRhPaAZWASH2s',
  authDomain: 'duomatch-bb--ai.firebaseapp.com',
  projectId: 'duomatch-bb--ai',
  storageBucket: 'duomatch-bb--ai.firebasestorage.app',
  messagingSenderId: '910223855292',
  // REPLACE with the Web app id from the console. The value below is a
  // placeholder; Google sign-in fails until it is the real web appId.
  appId: 'REPLACE_WITH_WEB_APP_ID',
};
