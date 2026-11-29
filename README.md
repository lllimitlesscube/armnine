# Smart Study — Vocab Scanner (เครื่องมือสแกนคำศัพท์)

Camera-based English → Thai academic vocabulary scanner available both as an **iOS Safari Web App (PWA)** and a **Native Flutter iOS/Android App**, at **\$0 cost**.

---

## 1. Use on iPhone Immediately via Website / PWA (`web_app/`)

The standalone website in `web_app/` works directly in **iPhone Safari** with live rear-camera scanning (Tesseract.js Web Worker), full-page photo capture, bundled offline vocabulary (`web_app/data/vocab_core.json`), free online EN→TH translation, and English speech synthesis.

### Host for Free with HTTPS (Required by iPhone Camera)
iOS Safari only grants live camera access (`getUserMedia`) on **HTTPS** URLs:

1. Push this project to a GitHub repository (`main` or `master` branch).
2. In your GitHub repo, open **Settings → Pages** and set **Source** to **GitHub Actions**.
3. The workflow `.github/workflows/deploy_web_pages.yml` deploys `web_app/` automatically to `https://<username>.github.io/<repo>/`.
4. Open that URL in **iPhone Safari**, tap **Share → Add to Home Screen**, and launch **Vocab Scanner** as a standalone full-screen app.

### Preview Locally on PC
```powershell
npx serve web_app
```
*(Or `python -m http.server 8080 -d web_app` — note that live camera over LAN IP requires HTTPS, whereas `http://localhost` works on your PC and `Upload Photo` / `Sample Page` work everywhere.)*

---

## 2. Native Flutter iOS & Android App (`lib/`, `ios/`, `android/`)

### Build iOS `.ipa` from Windows (Free Cloud Mac)
1. Push to GitHub and open **Actions → Build iOS IPA** (`.github/workflows/build_ios_ipa.yml`).
2. Download `SmartStudyVocab-iOS.ipa` and install onto your iPhone via **Sideloadly** with your free Apple ID.
3. On iPhone: enable **Developer Mode** and **Settings → General → VPN & Device Management → Trust**.

### Run on iPhone Using a Mac (Free)
```bash
flutter pub get
cd ios && pod install && cd ..
open ios/Runner.xcworkspace
```

### Run on Android Phone (From Windows)
```powershell
flutter run
```
Or install the built APK at `build/app/outputs/flutter-apk/app-debug.apk`.
