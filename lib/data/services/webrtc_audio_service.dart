import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/realtime_socket_service.dart';

/// Dịch vụ truyền nhận âm thanh thoại thời gian thực (VoIP) qua WebRTC P2P.
/// Trao đổi SDP Offer/Answer và ICE Candidates qua MySQL Backend + Socket.IO.
class WebRtcAudioService {
  WebRtcAudioService({
    BackendApiClient? apiClient,
    RealtimeSocketService? realtimeService,
  })  : _apiClient = apiClient ?? HttpBackendApiClient.shared,
        _realtime = realtimeService ?? SocketIoRealtimeService.shared;

  final BackendApiClient _apiClient;
  final RealtimeSocketService _realtime;

  RTCPeerConnection? _peerConnection;
  MediaStream? _localStream;
  MediaStream? _remoteStream;
  StreamSubscription<Map<String, dynamic>>? _callSignalSub;

  String? _activeCallId;
  bool _isCaller = false;
  bool _remoteDescriptionSet = false;
  final Set<String> _processedCandidateIds = <String>{};

  static const Map<String, dynamic> _rtcConfiguration = <String, dynamic>{
    'iceServers': <Map<String, String>>[
      {'urls': 'stun:stun.l.google.com:19302'},
      {'urls': 'stun:stun1.l.google.com:19302'},
      {'urls': 'stun:stun2.l.google.com:19302'},
    ],
    'sdpSemantics': 'unified-plan',
  };

  Future<void> _initConnection(String callId, {required bool isCaller}) async {
    _activeCallId = callId;
    _isCaller = isCaller;
    _remoteDescriptionSet = false;
    _processedCandidateIds.clear();

    _peerConnection = await createPeerConnection(_rtcConfiguration);

    final mediaConstraints = <String, dynamic>{
      'audio': <String, bool>{
        'echoCancellation': true,
        'noiseSuppression': true,
        'autoGainControl': true,
      },
      'video': false,
    };

    try {
      _localStream = await navigator.mediaDevices.getUserMedia(mediaConstraints);
      for (final track in _localStream!.getAudioTracks()) {
        await _peerConnection!.addTrack(track, _localStream!);
      }
      debugPrint('[WebRtcAudioService] 🎙️ Đã kích hoạt Microphone cục bộ');
    } catch (e) {
      debugPrint('[WebRtcAudioService] Lỗi mở Microphone: $e');
    }

    _peerConnection!.onTrack = (RTCTrackEvent event) {
      debugPrint(
        '[WebRtcAudioService] 🔊 Nhận audio track từ đối phương: ${event.track.kind}',
      );
      if (event.streams.isNotEmpty) {
        _remoteStream = event.streams[0];
      }
    };

    _peerConnection!.onIceCandidate = (RTCIceCandidate candidate) {
      if (candidate.candidate == null || _activeCallId == null) return;
      final candidateMap = <String, dynamic>{
        'candidate': candidate.candidate,
        'sdpMid': candidate.sdpMid,
        'sdpMLineIndex': candidate.sdpMLineIndex,
      };
      final patchKey =
          _isCaller ? 'appendCallerCandidate' : 'appendReceiverCandidate';
      _apiClient.patch('/api/calls/$_activeCallId', <String, dynamic>{
        patchKey: candidateMap,
      }).catchError((Object err) {
        debugPrint('[WebRtcAudioService] Lỗi ghi ICE candidate: $err');
        return <String, dynamic>{};
      });
    };
  }

  Future<void> _applyCandidates(List<dynamic>? rawCandidates) async {
    if (rawCandidates == null || _peerConnection == null) return;
    for (final item in rawCandidates) {
      if (item is Map) {
        final cStr = item['candidate']?.toString() ?? '';
        if (cStr.isNotEmpty && !_processedCandidateIds.contains(cStr)) {
          _processedCandidateIds.add(cStr);
          final candidate = RTCIceCandidate(
            cStr,
            item['sdpMid']?.toString(),
            (item['sdpMLineIndex'] as num?)?.toInt(),
          );
          await _peerConnection?.addCandidate(candidate);
        }
      }
    }
  }

  Future<void> startAsCaller(String callId) async {
    await _initConnection(callId, isCaller: true);
    if (_peerConnection == null) return;

    final offer = await _peerConnection!.createOffer(<String, dynamic>{
      'offerToReceiveAudio': 1,
      'offerToReceiveVideo': 0,
    });
    await _peerConnection!.setLocalDescription(offer);

    await _apiClient.patch('/api/calls/$callId', <String, dynamic>{
      'sdpOffer': <String, dynamic>{
        'type': offer.type,
        'sdp': offer.sdp,
      },
    });

    debugPrint('[WebRtcAudioService] 📤 Đã gửi SDP Offer lên Backend');

    _realtime.joinRoom('call:$callId');
    await _callSignalSub?.cancel();
    _callSignalSub = _realtime.events('call:updated').listen((data) async {
      if (data['callId']?.toString() != callId || _peerConnection == null) {
        return;
      }

      final answerData = data['sdpAnswer'] as Map<String, dynamic>?;
      if (answerData != null && !_remoteDescriptionSet) {
        _remoteDescriptionSet = true;
        final answerDesc = RTCSessionDescription(
          answerData['sdp'] as String?,
          answerData['type'] as String?,
        );
        debugPrint('[WebRtcAudioService] 📥 Nhận và thiết lập SDP Answer');
        await _peerConnection!.setRemoteDescription(answerDesc);
      }

      await _applyCandidates(data['receiverCandidates'] as List<dynamic>?);
    });
  }

  Future<void> _applyOfferAndSendAnswer(
    String callId,
    Map<String, dynamic> offerData,
  ) async {
    if (_peerConnection == null || _remoteDescriptionSet) return;
    final sdp = offerData['sdp'] as String?;
    final type = offerData['type'] as String?;
    if (sdp == null || sdp.isEmpty || type == null || type.isEmpty) return;

    _remoteDescriptionSet = true;
    try {
      final offerDesc = RTCSessionDescription(sdp, type);
      debugPrint('[WebRtcAudioService] 📥 Thiết lập SDP Offer từ Caller');
      await _peerConnection!.setRemoteDescription(offerDesc);

      final answer = await _peerConnection!.createAnswer(<String, dynamic>{
        'offerToReceiveAudio': 1,
        'offerToReceiveVideo': 0,
      });
      await _peerConnection!.setLocalDescription(answer);

      await _apiClient.patch('/api/calls/$callId', <String, dynamic>{
        'sdpAnswer': <String, dynamic>{
          'type': answer.type,
          'sdp': answer.sdp,
        },
      });
      debugPrint('[WebRtcAudioService] 📤 Đã gửi SDP Answer lên Backend');
    } catch (e) {
      _remoteDescriptionSet = false;
      debugPrint('[WebRtcAudioService] ⚠️ Lỗi xử lý SDP Offer/Answer: $e');
    }
  }

  Future<void> answerCall(String callId) async {
    await _initConnection(callId, isCaller: false);
    if (_peerConnection == null) return;

    // Tham gia phòng signaling TRƯỚC khi kiểm tra Offer để không bỏ lỡ gói SDP vừa tới.
    _realtime.joinRoom('call:$callId');
    await _callSignalSub?.cancel();
    _callSignalSub = _realtime.events('call:updated').listen((liveData) async {
      if (liveData['callId']?.toString() != callId || _peerConnection == null) {
        return;
      }
      final liveOffer = liveData['sdpOffer'] as Map<String, dynamic>?;
      if (liveOffer != null && !_remoteDescriptionSet) {
        await _applyOfferAndSendAnswer(callId, liveOffer);
      }
      if (_remoteDescriptionSet) {
        await _applyCandidates(liveData['callerCandidates'] as List<dynamic>?);
      }
    });

    final resp = await _apiClient.get('/api/calls/$callId');
    final data = resp['call'] as Map<String, dynamic>?;
    final offerData = data?['sdpOffer'] as Map<String, dynamic>?;

    if (offerData != null && !_remoteDescriptionSet) {
      await _applyOfferAndSendAnswer(callId, offerData);
      await _applyCandidates(data?['callerCandidates'] as List<dynamic>?);
    } else if (!_remoteDescriptionSet) {
      debugPrint(
        '[WebRtcAudioService] ⏳ Chưa thấy SDP Offer từ Caller — đang chờ sự kiện call:updated...',
      );
    }
  }

  void setMuted(bool isMuted) {
    if (_localStream == null) return;
    for (final track in _localStream!.getAudioTracks()) {
      track.enabled = !isMuted;
    }
    debugPrint('[WebRtcAudioService] Microphone Mute: $isMuted');
  }

  Future<void> setSpeakerphone(bool isSpeakerOn) async {
    try {
      await Helper.setSpeakerphoneOn(isSpeakerOn);
      debugPrint('[WebRtcAudioService] Loa ngoài: $isSpeakerOn');
    } catch (e) {
      debugPrint('[WebRtcAudioService] Lỗi đổi loa: $e');
    }
  }

  Future<void> dispose() async {
    debugPrint('[WebRtcAudioService] 🛑 Giải phóng WebRTC VoIP...');
    if (_activeCallId != null) {
      _realtime.leaveRoom('call:$_activeCallId');
    }
    await _callSignalSub?.cancel();
    _callSignalSub = null;

    try {
      if (_localStream != null) {
        for (final track in _localStream!.getTracks()) {
          await track.stop();
        }
        await _localStream!.dispose();
        _localStream = null;
      }
      if (_remoteStream != null) {
        for (final track in _remoteStream!.getTracks()) {
          await track.stop();
        }
        await _remoteStream!.dispose();
        _remoteStream = null;
      }
      if (_peerConnection != null) {
        await _peerConnection!.close();
        await _peerConnection!.dispose();
        _peerConnection = null;
      }
    } catch (e) {
      debugPrint('[WebRtcAudioService] Lỗi dispose: $e');
    }

    _activeCallId = null;
    _remoteDescriptionSet = false;
    _processedCandidateIds.clear();
  }
}
