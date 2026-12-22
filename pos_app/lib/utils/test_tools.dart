/// Tools that delete data, only for test builds:
/// `flutter build apk --dart-define=POS_TEST_TOOLS=true`.
/// A normal build never shows them.
const bool testToolsEnabled = bool.fromEnvironment('POS_TEST_TOOLS');
