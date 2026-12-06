# News Reader – native app

Flutter app for iOS and Android, built on the same rules and texts as the web app in `../app/`. See the main
[README](../README.md#native-app-flutter) and [`gherkin/mobile_app.feature`](../gherkin/mobile_app.feature).

```sh
flutter test                    # unit, widget and shared Gherkin tests
flutter run                     # simulator or device
dart run tool/copy_i18n.dart    # after changing ../app/i18n/*.json
```
