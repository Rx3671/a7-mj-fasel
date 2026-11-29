# Fasel Plus

[![Flutter](https://img.shields.io/badge/flutter-%3E%3D3.10.3-blue.svg)](https://flutter.dev)
[![Platform](https://img.shields.io/badge/platform-Android%20%7C%20iOS%20%7C%20Windows%20%7C%20macOS%20%7C%20Linux%20%7C%20Web%20%7C%20AndroidTV-red.svg)](https://flutter.dev)
[![License](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)

Fasel Plus is a media streaming app built with Flutter. It is designed to be fast, beautiful, and fluid on phones, desktop, and Android TV. 

> **Disclaimer:** This is an unofficial client application. It uses `faselplus.ac` as its content source. To use this application, you must have a valid, active account and subscription on the official Fasel Plus platform.

---

## Key Features

- **Custom Video Player:** Built on top of `media_kit` with double-tap to seek, skip intro overlays, and HLS streaming quality selector.
- **TV Support:** Out-of-the-box Android TV integration with custom focus states and D-pad container navigation.
- **Optimized Scraper:** A regex-based parser that resolves watch URLs in milliseconds without loading heavy DOM elements.
- **Offline Downloads:** Background file downloader that downloads on multiple threads and recovers from network drops.
- **User Profiles:** Support for multiple user profiles, customizable avatars, and parent restrictions.

---

## Tech Stack

- **Frontend:** Flutter & Dart (SDK `>=3.10.3`).
- **Architecture:** Clean Architecture with singleton services for data fetching and state management.
- **Network:** Dio and a custom TCP connection-pooled client (`FastNetworkClient`) for rapid API requests.
- **Player Core:** `media_kit` and `video_player_media_kit`.
- **Database & Storage:** SQLite (`sqflite`), `shared_preferences`, and persistent cookie jars.

---

## Directory Structure

```text
lib/
├── core/
│   ├── constants/       # Global styling tokens
│   ├── extensions/      # Responsive design and helper extensions
│   ├── models/          # Movie, Episode, and progress data models
│   ├── platform/        # Native platform initialization helpers
│   ├── theme/           # ThemeData configurations
│   ├── utils/           # Shared utilities (cache, connection)
│   └── widgets/         # Globally shared reusable UI widgets
├── features/
│   ├── details/         # Details page and season/episode lists
│   ├── home/            # Main grids, recommendations, and hero sliders
│   ├── player/          # Video player page and controller overlays
│   ├── profile/         # Settings, downloads, and history pages
│   └── search/          # Search UI and recommendations
├── services/            # Specialized API & Scraping service layer
└── main.dart            # Application entry point
```

---

## Getting Started

### Installation
1. Clone the project and download the dependencies:
   ```bash
   git clone https://github.com/Rx3671/myapp1.git
   cd myapp1
   flutter pub get
   ```

### Running the App
- **Windows Desktop:**
  ```bash
  flutter run -d windows
  ```
- **Mobile Emulator / Default Device:**
  ```bash
  flutter run
  ```

### Device Preview Toggle (Development Only)
If you want to test responsive layout scaling across different devices during development, you can turn on Device Preview in `lib/main.dart`:
```dart
runApp(
  ValueListenableBuilder<bool>(
    valueListenable: useDevicePreviewNotifier,
    builder: (context, enabled, _) {
      if (enabled) {
        return DevicePreview(
          enabled: !kReleaseMode,
          builder: (context) => const FaselplusApp(),
        );
      } else {
        return const FaselplusApp();
      }
    },
  ),
);
```

### Running Tests
To run the unit tests:
```bash
flutter test
```

---

## License
This project is licensed under the MIT License. See [LICENSE](LICENSE) for details.
