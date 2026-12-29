import 'dart:io' show File;
import 'dart:typed_data';

import 'api_client.dart';
import 'api_models.dart';

/// A file on its way up AS IT IS (audit 2026-12-28, DT-05). A video used to travel as text inside JSON: a third larger, and in
/// the phone's memory three times (the file, its text, the text in its envelope).
class AskodoxUpload {
  /// On the phone's disk: read piece by piece while it goes up, never the whole of it in memory.
  const AskodoxUpload.path(String this.path, {this.name = 'video.mp4', this.mime = 'video/mp4'}) : bytes = null;

  /// In memory already (the picker read it): it goes up from there, no second copy is made.
  const AskodoxUpload.bytes(Uint8List this.bytes, {this.name = 'video.mp4', this.mime = 'video/mp4'}) : path = null;

  final String? path;
  final Uint8List? bytes;
  final String name;
  final String mime;

  static const _piece = 64 * 1024;

  Future<int> length() async => bytes?.length ?? await File(path!).length();

  Stream<List<int>> open() {
    final all = bytes;
    return all == null ? File(path!).openRead() : _pieces(all);
  }

  /// Windows on the same memory.
  static Stream<List<int>> _pieces(Uint8List all) async* {
    for (var at = 0; at < all.length; at += _piece) {
      yield Uint8List.sublistView(all, at, at + _piece < all.length ? at + _piece : all.length);
    }
  }

  /// The whole of it, only for a server that does not know the new way.
  Future<Uint8List> read() async => bytes ?? await File(path!).readAsBytes();
}

/// A client that can send a file as it is and gives the server's JSON answer back.
abstract interface class AskodoxFileClient {
  /// False = what is behind this client cannot (a test double).
  bool get sendsFiles;

  /// The file under the name `file`, with [fields] beside it. The waiting time grows with the size; a session that ran out is
  /// renewed and the file sent once more, as with every other request.
  Future<ApiResult<T>> sendFile<T>(String path,
      {required AskodoxUpload file, Map<String, String> fields = const {}, ApiRequestOptions options = const ApiRequestOptions()});
}

/// The server does not have this door at all (an older version), never "this shop is not there": that one has words of its own.
bool askodoxNoSuchDoor(ApiFailure failure) =>
    failure.statusCode == 405 || (failure.statusCode == 404 && const {'Not Found', 'Method Not Allowed'}.contains(failure.message));

/// Doors this server did not have, asked once in this run of the app: the next video goes the old way at once.
final Set<String> _missing = {};

/// [file] to [path]; where the server has no such door, once by [old] (text inside JSON).
Future<ApiResult<T>> askodoxSendFileOr<T>(ApiClient client, String path,
    {required AskodoxUpload file,
    required Future<ApiResult<T>> Function() old,
    Map<String, String> fields = const {},
    ApiRequestOptions options = const ApiRequestOptions()}) async {
  final Object sender = client;
  if (sender is! AskodoxFileClient || !sender.sendsFiles || _missing.contains(path)) return old();
  final sent = await sender.sendFile<T>(path, file: file, fields: fields, options: options);
  if (sent is! ApiError<T> || !askodoxNoSuchDoor(sent.failure)) return sent;
  _missing.add(path);
  return old();
}
