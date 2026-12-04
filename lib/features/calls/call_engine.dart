import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../core/api/api_client.dart';
import '../../core/api/api_models.dart';

/// Call states the server sends (app_calls.py).
const askodoxCallLiveStates = {'ringing', 'accepted'};

/// True when a call is over for good (no more polling).
bool askodoxCallFinished(String state) => const {'ended', 'declined', 'missed'}.contains(state);

/// Short words for a call state, in the app language.
String askodoxCallStateText(String state, {required bool te, required bool caller, String reason = ''}) =>
    switch (state) {
      'ringing' => caller ? (te ? 'రింగ్ అవుతోంది…' : 'Ringing…') : (te ? 'కాల్ వస్తోంది' : 'Incoming call'),
      'accepted' => te ? 'మాట్లాడుతున్నారు' : 'On call',
      'ai' => te ? 'ASKODOX AI జవాబిస్తోంది' : 'ASKODOX AI is answering',
      'missed' => reason == 'busy' ? (te ? 'వేరే కాల్‌లో ఉన్నారు' : 'On another call') : (te ? 'ఎత్తలేదు' : 'No answer'),
      'declined' => te ? 'ఇప్పుడు కుదరదన్నారు' : 'Declined',
      _ => te ? 'కాల్ ముగిసింది' : 'Call ended',
    };

/// ONE in-app call (owner 2026-12-01): audio only over WebRTC, set up through `/api/calls` (offer / answer / ICE
/// by short polls). Voice goes phone to phone (or through the TURN relay); nothing of it reaches the server.
class AskodoxCallEngine extends ChangeNotifier {
  AskodoxCallEngine(this._api);

  final ApiClient _api;
  RTCPeerConnection? _pc;
  MediaStream? _mic;
  Timer? _poll;
  final List<Map<String, Object?>> _pending = [];
  int _iceAfter = 0;
  bool _sending = false, _disposed = false, _remoteSet = false;

  String id = '';
  String state = '';
  String side = '';
  String peer = '';
  String reason = '';
  String error = '';
  bool muted = false, speaker = false;
  DateTime? connectedAt;

  bool get caller => side == 'caller';

  Future<List<Map<String, Object?>>> _iceServers() async {
    final result = await _api.get<Map<String, Object?>>('/api/calls/ice');
    if (result is ApiSuccess<Map<String, Object?>>) {
      return [
        for (final s in (result.data['ice_servers'] as List? ?? const [])) if (s is Map) s.cast<String, Object?>()
      ];
    }
    return const [
      {'urls': 'stun:stun.l.google.com:19302'}
    ];
  }

  Future<void> _setUp() async {
    _mic = await navigator.mediaDevices.getUserMedia({'audio': true, 'video': false});
    _pc = await createPeerConnection({'iceServers': await _iceServers(), 'sdpSemantics': 'unified-plan'});
    for (final track in _mic!.getAudioTracks()) {
      await _pc!.addTrack(track, _mic!);
    }
    _pc!.onIceCandidate = (candidate) {
      if (candidate.candidate == null) return;
      _pending.add({
        'candidate': candidate.candidate,
        'sdpMid': candidate.sdpMid,
        'sdpMLineIndex': candidate.sdpMLineIndex,
      });
      unawaited(_flushIce());
    };
    _pc!.onConnectionState = (s) {
      if (s == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        connectedAt ??= DateTime.now();
        _changed();
      }
    };
    await Helper.setSpeakerphoneOn(false);
  }

  Future<void> _flushIce() async {
    if (_sending || id.isEmpty || _pending.isEmpty) return;
    _sending = true;
    final batch = List<Map<String, Object?>>.of(_pending);
    _pending.clear();
    try {
      await _api.post<Map<String, Object?>>('/api/calls/$id/ice', body: {'candidates': batch});
    } catch (_) {
      _pending.insertAll(0, batch);
    } finally {
      _sending = false;
    }
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void _read(Map<String, Object?> call) {
    id = '${call['id'] ?? id}';
    state = '${call['state'] ?? state}';
    side = '${call['side'] ?? side}';
    peer = '${call['peer'] ?? peer}';
    reason = '${call['end_reason'] ?? ''}';
    about = '${call['about_label'] ?? about}';
    reminder = '${call['reminder'] ?? reminder}';
    aboutKind = '${call['about_kind'] ?? aboutKind}';
    business = '${call['business_id'] ?? business}';
  }

  /// A shop's baaki reminder call (owner 2026-12-02): the fixed words ASKODOX Answer says, and the shop.
  String reminder = '';

  /// shop / item / order / delivery / payment / dues / reminder ('' = a plain number call).
  String aboutKind = '';
  String business = '';

  /// What the call is about ("Order", "Item: Rice"), '' for a plain number call.
  String about = '';

  /// Call a 10-digit number. A number not on ASKODOX comes back as error 'not_on_askodox' (offer an AI link).
  Future<void> callNumber(String number) => _start({'to': number});

  /// Call a SHOP from where the Call button was pressed (owner 2026-12-02): `about` = shop / item / order /
  /// delivery / payment / dues and `ref` = that thing's id. The shop's owner is called; in ASKODOX Answer mode
  /// the answer comes at once from that shop's real records (nothing rings).
  Future<void> callShop(String business, {String about = 'shop', String ref = ''}) =>
      _start({'business': business, 'about': about, 'ref': ref});

  /// Call from an order (owner 2026-12-02): the customer calls the shop (`who` shop) or the delivery person
  /// (`who` delivery); the shop / delivery person calls the customer. The server decides who is reached.
  Future<void> callFromOrder(String order, {String who = 'shop'}) => _start({'order': order, 'who': who});

  Future<void> _start(Map<String, String> who) async {
    try {
      await _setUp();
      final offer = await _pc!.createOffer({'offerToReceiveAudio': true});
      await _pc!.setLocalDescription(offer);
      final result =
          await _api.post<Map<String, Object?>>('/api/calls', body: {...who, 'offer': offer.sdp ?? ''});
      if (result is ApiSuccess<Map<String, Object?>>) {
        _read((result.data['call'] as Map).cast<String, Object?>());
        unawaited(_flushIce());
        _startPolling();
      } else {
        final failure = (result as ApiError<Map<String, Object?>>).failure;
        error = failure.statusCode == 404 ? 'not_on_askodox' : (failure.message ?? 'failed');
        await _close();
      }
    } catch (_) {
      error = 'failed';
      await _close();
    }
    _changed();
  }

  /// Open a call by id (incoming ring, or after a push tap).
  Future<void> open(String callId) async {
    id = callId;
    final result = await _api.get<Map<String, Object?>>('/api/calls/$callId');
    final call = result is ApiSuccess<Map<String, Object?>> ? result.data['call'] : null;
    if (call is Map) {
      _read(call.cast<String, Object?>());
      _offer = '${call['offer'] ?? ''}';
      if (!caller && state == 'ringing') _startPolling();
    } else {
      error = 'not_found';
    }
    _changed();
  }

  String _offer = '';

  Future<void> answer() async {
    if (_offer.isEmpty) return;
    try {
      await _setUp();
      await _pc!.setRemoteDescription(RTCSessionDescription(_offer, 'offer'));
      _remoteSet = true;
      final reply = await _pc!.createAnswer({'offerToReceiveAudio': true});
      await _pc!.setLocalDescription(reply);
      final result =
          await _api.post<Map<String, Object?>>('/api/calls/$id/answer', body: {'sdp': reply.sdp ?? ''});
      if (result is ApiSuccess<Map<String, Object?>>) {
        _read((result.data['call'] as Map).cast<String, Object?>());
        unawaited(_flushIce());
        _startPolling();
      } else {
        error = 'failed';
        await _close();
      }
    } catch (_) {
      error = 'failed';
      await _close();
    }
    _changed();
  }

  /// Hang up / cancel / decline. [why] 'ai' = the person called lets ASKODOX AI answer.
  Future<void> end({String why = 'hangup'}) async {
    if (id.isNotEmpty) {
      try {
        final result = await _api.post<Map<String, Object?>>('/api/calls/$id/end', body: {'reason': why});
        if (result is ApiSuccess<Map<String, Object?>>) _read((result.data['call'] as Map).cast<String, Object?>());
      } catch (_) {}
    }
    await _close();
    _changed();
  }

  void toggleMute() {
    muted = !muted;
    for (final track in _mic?.getAudioTracks() ?? const <MediaStreamTrack>[]) {
      track.enabled = !muted;
    }
    _changed();
  }

  Future<void> toggleSpeaker() async {
    speaker = !speaker;
    await Helper.setSpeakerphoneOn(speaker);
    _changed();
  }

  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(milliseconds: 1200), (_) => unawaited(_tickOnce()));
  }

  Future<void> _tickOnce() async {
    if (id.isEmpty || _disposed) return;
    try {
      final result = await _api.get<Map<String, Object?>>('/api/calls/$id',
          options: ApiRequestOptions(query: {'since': '$_iceAfter'}));
      if (result is! ApiSuccess<Map<String, Object?>>) return;
      final call = (result.data['call'] as Map).cast<String, Object?>();
      _read(call);
      final answerSdp = '${call['answer'] ?? ''}';
      if (caller && answerSdp.isNotEmpty && !_remoteSet && _pc != null) {
        await _pc!.setRemoteDescription(RTCSessionDescription(answerSdp, 'answer'));
        _remoteSet = true;
      }
      if (_remoteSet && _pc != null) {
        for (final c in (call['ice'] as List? ?? const [])) {
          if (c is Map) {
            await _pc!.addCandidate(RTCIceCandidate('${c['candidate']}', c['sdpMid'] as String?,
                (c['sdpMLineIndex'] as num?)?.toInt()));
          }
        }
        _iceAfter = (call['ice_after'] as num?)?.toInt() ?? _iceAfter;
      }
      unawaited(_flushIce());
      if (askodoxCallFinished(state) || state == 'ai') {
        _poll?.cancel();
        await _close();
      }
      _changed();
    } catch (_) {
      // A missed poll is fine; the next one catches up.
    }
  }

  Future<void> _close() async {
    _poll?.cancel();
    try {
      for (final track in _mic?.getTracks() ?? const <MediaStreamTrack>[]) {
        await track.stop();
      }
      await _mic?.dispose();
      await _pc?.close();
    } catch (_) {}
    _mic = null;
    _pc = null;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_close());
    super.dispose();
  }
}
