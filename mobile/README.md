# HSM CUE AI mobile app

This Flutter application targets Android and Web from one Dart codebase.

## Run locally

```bash
flutter pub get
flutter run -d chrome
```

For Android:

```bash
flutter devices
flutter run
```

## Build

```bash
flutter build web --release
flutter build apk --release
```

The GitHub Actions workflow builds both targets and uploads the outputs as an artifact.
