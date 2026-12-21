import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/sos_event.dart';
import 'package:sos_safe_family/data/services/encrypted_local_db_service.dart';
import 'package:sos_safe_family/data/services/sos_audio_service.dart';
import 'package:sos_safe_family/data/services/sos_service.dart';

class _FakeAudioHardware implements SosAudioHardwareBackend {
  _FakeAudioHardware({Uint8List? fakeRecordedBytes, this.canRecord = true})
      : _fakeRecordedBytes =
            fakeRecordedBytes ?? Uint8List.fromList(List<int>.generate(128, (i) => i));

  final Uint8List _fakeRecordedBytes;
  final bool canRecord;
  bool recording = false;
  Uint8List? lastPlayedBytes;
  int stopPlaybackCalls = 0;
  VoidCallback? onPlaybackCompleted;

  @override
  void setOnPlaybackCompleted(VoidCallback? callback) {
    onPlaybackCompleted = callback;
  }

  void simulatePlaybackCompleted() {
    onPlaybackCompleted?.call();
  }

  @override
  Future<bool> startRecording({required int maxSeconds}) async {
    if (!canRecord) return false;
    recording = true;
    return true;
  }

  @override
  Future<Uint8List?> stopRecording() async {
    if (!recording) return null;
    recording = false;
    return _fakeRecordedBytes;
  }

  @override
  Future<bool> playAudio(Uint8List bytes) async {
    lastPlayedBytes = bytes;
    return true;
  }

  @override
  Future<void> stopAudio() async {
    stopPlaybackCalls++;
  }
}

void main() {
  group('SosAudioService — Ghi âm SOS 15s mã hóa E2EE AES-256-GCM', () {
    test('records, encrypts with AES-256-GCM, decrypts and plays back cleanly', () async {
      final sampleAudio = Uint8List.fromList(
        List<int>.generate(256, (i) => (i * 7 + 13) % 256),
      );
      final fakeHw = _FakeAudioHardware(fakeRecordedBytes: sampleAudio);
      final service = SosAudioService(backend: fakeHw);
      final sessionKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));

      final encrypted = await service.recordAndEncrypt(
        sessionKey: sessionKey,
        maxDuration: const Duration(milliseconds: 40),
      );

      expect(encrypted, isNotNull);
      expect(encrypted!.encryptedBase64, isNotEmpty);
      expect(encrypted.mimeType, 'audio/mp4');

      // Giải mã bằng đúng khóa -> khớp byte gốc
      final decrypted = await service.decryptAudioBytes(
        encryptedBase64: encrypted.encryptedBase64,
        sessionKey: sessionKey,
      );
      expect(decrypted, equals(sampleAudio));

      // Giải mã bằng sai khóa -> ném lỗi xác thực MAC
      final wrongKey = Uint8List.fromList(List<int>.generate(32, (i) => 255 - i));
      await expectLater(
        service.decryptAudioBytes(
          encryptedBase64: encrypted.encryptedBase64,
          sessionKey: wrongKey,
        ),
        throwsA(isA<SecretBoxAuthenticationError>()),
      );

      // Phát lại phía người nhận
      final played = await service.decryptAndPlay(
        encryptedBase64: encrypted.encryptedBase64,
        sessionKey: sessionKey,
      );
      expect(played, isTrue);
      expect(fakeHw.lastPlayedBytes, equals(sampleAudio));
    });

    test('AppState decrypts incoming SOS with encryptedAudio and plays it back', () async {
      final rawAudio = Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
      final fakeHw = _FakeAudioHardware(fakeRecordedBytes: rawAudio);
      final audioService = SosAudioService(backend: fakeHw);
      final localDb = EncryptedLocalDbService(
        backend: InMemoryEncryptedDbBackend(),
        fixedKeyForTesting: Uint8List.fromList(List<int>.filled(32, 9)),
      );

      final senderState = AppState(
        sosAudioService: SosAudioService(backend: _FakeAudioHardware(canRecord: false)),
        encryptedLocalDb: localDb,
      );
      final receiverState = AppState(
        sosAudioService: audioService,
        encryptedLocalDb: localDb,
      );

      final sessionKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 3));
      final event = await senderState.activateSos(
        lat: 21.0285,
        lng: 105.8542,
        isMocked: false,
        senderName: 'Phạm Văn Tùng',
      );
      final payload = await SosService().encryptEvent(
        event: event,
        key: sessionKey,
        audioBytes: rawAudio,
        audioDurationSec: 15,
      );

      final received = await receiverState.receiveIncomingSos(
        encryptedEventBase64: payload.encryptedEvent,
        encryptedLocationBase64: payload.encryptedLocation,
        key: sessionKey,
        encryptedAudioBase64: payload.encryptedAudio,
        audioDurationSec: payload.audioDurationSec,
        audioMimeType: payload.audioMimeType,
      );

      expect(received, isNotNull);
      expect(received!.hasAudio, isTrue);
      expect(received.audioDurationSec, 15);
      expect(receiverState.hasIncomingSosAudio, isTrue);

      final played = await receiverState.playIncomingSosAudio();
      expect(played, isTrue);
      expect(fakeHw.lastPlayedBytes, equals(rawAudio));

      await receiverState.stopIncomingSosAudio();
      expect(fakeHw.stopPlaybackCalls, greaterThanOrEqualTo(1));
    });

    test('native playback completion callback resets isPlayingSosAudio and notifies listeners', () async {
      final rawAudio = Uint8List.fromList(<int>[11, 22, 33, 44, 55]);
      final fakeHw = _FakeAudioHardware(fakeRecordedBytes: rawAudio);
      final audioService = SosAudioService(backend: fakeHw);
      final localDb = EncryptedLocalDbService(
        backend: InMemoryEncryptedDbBackend(),
        fixedKeyForTesting: Uint8List.fromList(List<int>.filled(32, 12)),
      );
      final receiverState = AppState(
        sosAudioService: audioService,
        encryptedLocalDb: localDb,
      );

      final sessionKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 5));
      final payload = await SosService().encryptEvent(
        event: SosEvent(
          sosId: 'sos-audio-complete-1',
          senderName: 'Tùng Gửi',
          lat: 21.0285,
          lng: 105.8542,
          isMocked: false,
          timestamp: DateTime.now(),
        ),
        key: sessionKey,
        audioBytes: rawAudio,
        audioDurationSec: 15,
      );

      await receiverState.receiveIncomingSos(
        encryptedEventBase64: payload.encryptedEvent,
        encryptedLocationBase64: payload.encryptedLocation,
        key: sessionKey,
        encryptedAudioBase64: payload.encryptedAudio,
        audioDurationSec: payload.audioDurationSec,
        audioMimeType: payload.audioMimeType,
      );

      int notifyCount = 0;
      receiverState.addListener(() {
        notifyCount++;
      });

      final played = await receiverState.playIncomingSosAudio();
      expect(played, isTrue);
      expect(audioService.isPlaying, isTrue);
      expect(receiverState.isPlayingSosAudio, isTrue);
      final countAfterPlay = notifyCount;

      // Mô phỏng Android MediaPlayer.setOnCompletionListener gửi onSosAudioCompleted về Flutter.
      fakeHw.simulatePlaybackCompleted();

      expect(audioService.isPlaying, isFalse);
      expect(receiverState.isPlayingSosAudio, isFalse);
      expect(notifyCount, greaterThan(countAfterPlay));

      receiverState.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(fakeHw.onPlaybackCompleted, isNull);
    });

    test('overlapping AppState lifecycles preserve newer AppState onSosAudioCompleted handler', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('vn.atbm.sos/audio');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'playSosAudio') return true;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final localDb = EncryptedLocalDbService(
        backend: InMemoryEncryptedDbBackend(),
        fixedKeyForTesting: Uint8List.fromList(List<int>.filled(32, 19)),
      );
      final state1 = AppState(encryptedLocalDb: localDb);
      final state2 = AppState(encryptedLocalDb: localDb);

      final sessionKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 7));
      final rawAudio = Uint8List.fromList(<int>[9, 8, 7, 6, 5]);
      final payload = await SosService().encryptEvent(
        event: SosEvent(
          sosId: 'sos-overlap-1',
          senderName: 'Overlap Sender',
          lat: 21.0285,
          lng: 105.8542,
          isMocked: false,
          timestamp: DateTime.now(),
        ),
        key: sessionKey,
        audioBytes: rawAudio,
        audioDurationSec: 5,
      );
      await state2.receiveIncomingSos(
        encryptedEventBase64: payload.encryptedEvent,
        encryptedLocationBase64: payload.encryptedLocation,
        key: sessionKey,
        encryptedAudioBase64: payload.encryptedAudio,
        audioDurationSec: payload.audioDurationSec,
        audioMimeType: payload.audioMimeType,
      );
      expect(await state2.playIncomingSosAudio(), isTrue);
      expect(state2.isPlayingSosAudio, isTrue);

      // Disposing older state1 must NOT clear state2's MethodChannel handler.
      state1.dispose();
      await Future<void>.delayed(Duration.zero);

      var notified = false;
      state2.addListener(() => notified = true);

      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onSosAudioCompleted'),
        ),
        (_) {},
      );

      expect(state2.isPlayingSosAudio, isFalse);
      expect(notified, isTrue);

      state2.dispose();
      await Future<void>.delayed(Duration.zero);
    });
  });
}
