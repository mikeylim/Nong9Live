// Placeholder until `flutterfire configure` generates the real file.
// Until then the app runs in phone-only mode (no sign-in, no sync).
import 'package:firebase_core/firebase_core.dart';

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform =>
      throw UnsupportedError('Firebase is not configured yet. Run `flutterfire configure`.');
}
