import 'package:image_picker/image_picker.dart';

/// Shared device-media capture path for ASKODOX multimodal requests.
///
/// Keeps camera/gallery acquisition separate from reasoning so every captured
/// image can be sent through the same Vision API -> ASKODOX deal/OASAT flow.
class MultimodalCaptureService {
  MultimodalCaptureService({ImagePicker? picker})
      : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;

  Future<XFile?> captureCamera() => _pick(ImageSource.camera);

  Future<XFile?> chooseGallery() => _pick(ImageSource.gallery);

  Future<XFile?> chooseVideo() => _pickVideo(ImageSource.gallery);

  /// Live camera (owner 2026-11-30): record up to ONE minute now; the clip is studied like any video.
  Future<XFile?> recordLive() => _pickVideo(ImageSource.camera, max: const Duration(seconds: 60));

  /// Cash count video (owner 2026-12-02): notes counted by hand on camera, up to TWO minutes.
  Future<XFile?> recordCashVideo() => _pickVideo(ImageSource.camera, max: const Duration(minutes: 2));

  /// Once round a thing (owner 2026-12-31), or the thing turned before the phone: twenty seconds are more than enough.
  Future<XFile?> recordTurn() => _pickVideo(ImageSource.camera, max: const Duration(seconds: 20));

  /// Several photos at once (the chat accepts up to [limit]).
  Future<List<XFile>> chooseGalleryMulti({int limit = 4}) async {
    try {
      return await _picker.pickMultiImage(imageQuality: 85, maxWidth: 1600, limit: limit < 2 ? 2 : limit);
    } catch (error) {
      throw MultimodalCaptureException('image', error);
    }
  }

  Future<XFile?> _pick(ImageSource source) async {
    try {
      return await _picker.pickImage(
        source: source,
        imageQuality: 85,
        maxWidth: 1600,
      );
    } catch (error) {
      throw MultimodalCaptureException('image', error);
    }
  }

  Future<XFile?> _pickVideo(ImageSource source, {Duration max = const Duration(seconds: 30)}) async {
    try {
      return await _picker.pickVideo(
        source: source,
        maxDuration: max,
      );
    } catch (error) {
      throw MultimodalCaptureException('video', error);
    }
  }
}

class MultimodalCaptureException implements Exception {
  const MultimodalCaptureException(this.mediaType, this.cause);

  final String mediaType;
  final Object cause;

  @override
  String toString() => 'Unable to open $mediaType picker: $cause';
}
