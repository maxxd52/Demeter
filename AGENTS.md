# Demeter Repository Guidelines

## Key Commands
- Install dependencies: `flutter pub get`
- Run tests: `flutter test`
- Static analysis: `flutter analyze`
- Build Android debug APK: `flutter build apk --debug`

## Conventions
- All code, comments, documentation, and tests MUST be in English.
- All user-facing UI strings in `lib/screens/` MUST be in Spanish.
- Follow TDD (`RED -> GREEN -> Refactor`); never weaken or delete assertions to force green tests.
- Keep `firmware/` sketches aligned with `IrrigationProtocol` in `lib/models/irrigation_protocol.dart`.
