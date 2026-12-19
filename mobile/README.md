# QuranConnect Mobile

A Flutter client for QuranConnect, built for Android and iOS. The mobile app
uses the existing Django user model through a versioned authentication API.

## Development setup

- Flutter 3.50.3 / Dart 3.14.3 (the current project toolchain)
- Android Studio and an Android emulator, or Xcode and an iOS simulator
- Python 3.12, PostgreSQL and the isolated backend development settings

Follow [the backend setup guide](../backend/MOBILE_AUTH.md), then start the
Django server from the backend directory:

```sh
python manage.py runserver 127.0.0.1:8000 --settings=config.mobile_dev_settings
```

In another terminal, from the mobile directory:

```sh
flutter pub get
flutter analyze
flutter test
flutter run -d emulator-5554
```

The debug client connects to 10.0.2.2:8000 on the Android emulator or
127.0.0.1:8000 on other local platforms. These settings are for development
only; use disposable test credentials. iOS development needs separate
simulator verification. The release client requires an HTTPS endpoint:

```sh
flutter run --dart-define=QURANCONNECT_API_BASE_URL=https://your-api.example/api/v1/auth/
```

## Authentication scope

- Welcome and student/scholar selection
- Registration against Django and server-side validation
- Username/password sign-in and 24-hour token sessions
- Account status, scholar verification status and sign-out

The token is held only in memory. Restarting the app requires signing in again.
Secure persistent session storage, complete dashboards, scholar verification,
bookings, messaging and AI features are subsequent milestones. The isolated
backend and local HTTP connection are not production deployments.

## Code organization

- `lib/auth/`: typed API models, networking and error handling
- `lib/screens/`: onboarding, authentication and signed-in account
- `lib/theme.dart`: shared QuranConnect visual theme
- `test/`: widget and API contract tests
