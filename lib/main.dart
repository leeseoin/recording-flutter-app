// 기존에 사용하던 녹음 앱 코드(/lib/main.dart)

import 'package:flutter/material.dart';
import 'package:record/record.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_saver/file_saver.dart';
import 'package:just_audio/just_audio.dart';
import 'package:logger/logger.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '음성 녹음 앱',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
        useMaterial3: true,
      ),
      home: const RecordingPage(),
    );
  }
}

class RecordingPage extends StatefulWidget {
  const RecordingPage({super.key});

  @override
  State<RecordingPage> createState() => _RecordingPageState();
}

class _RecordingPageState extends State<RecordingPage> {
  final _audioRecorder = AudioRecorder();
  final _audioPlayer = AudioPlayer();
  final _logger = Logger(
    printer: PrettyPrinter(
      methodCount: 0, // 스택 트레이스 숨김
      errorMethodCount: 5,
      lineLength: 80,
      colors: true,
      printEmojis: true,
      dateTimeFormat: DateTimeFormat.onlyTimeAndSinceStart,
    ),
  );

  bool _isRecording = false;
  String? _recordingPath;
  String? _finalWavPath;

  @override
  void initState() {
    super.initState();
    _requestPermissions();
  }

  Future<void> _requestPermissions() async {
    // 마이크 권한 요청.
    final micStatus = await Permission.microphone.request();
    _logger.i('[권한] 마이크 권한: ${micStatus.isGranted ? "허용됨" : "거부됨"}');

    // 안드로이드 저장소 권한 요청
    if (Platform.isAndroid) {
      // Android 13 (API 33) 이상에서는 세분화된 미디어 권한 사용
      final audioStatus = await Permission.audio.request();
      if (audioStatus.isGranted) {
        _logger.i('[권한] 오디오 저장 권한 허용됨 (Android 13+)');
      } else {
        // Android 12 이하에서는 storage 권한 요청
        final storageStatus = await Permission.storage.request();
        _logger.i(
            '[권한] 저장소 권한: ${storageStatus.isGranted ? "허용됨" : "거부됨"}');
      }
    }
  }

  Future<void> _startRecording() async {
    try {
      if (await _audioRecorder.hasPermission()) {
        final directory = await getTemporaryDirectory();
        // 녹음 원본은 임시 폴더에 저장합니다.
        _recordingPath = '${directory.path}/temp_recording.m4a';
        _logger.i('[녹음] 임시 저장 경로: $_recordingPath');

        // 사용 가능한 입력 장치 조회
        final devices = await _audioRecorder.listInputDevices();
        _logger.i('[녹음] 사용 가능한 입력 장치: ${devices.length}개');
        for (var device in devices) {
          _logger.i('[녹음]  - ${device.label} (ID: ${device.id})');
        }

        // 마이크 장치 찾기 (기본 또는 내장 마이크)
        InputDevice? micDevice;
        if (devices.isNotEmpty) {
          // 첫 번째 장치를 기본 마이크로 사용 (보통 내장 마이크)
          micDevice = devices.first;
          _logger.i('[녹음] 선택된 마이크: ${micDevice.label}');
        }

        // --- (핵심 1) 처음부터 16000Hz, 모노로 녹음하도록 설정 ---
        // const 제거! (device는 런타임에 결정됨)
        final config = RecordConfig(
          encoder: AudioEncoder.pcm16bits, // 인코더 설정
          sampleRate: 16000, // 목표 샘플레이트
          numChannels: 1, // 목표 채널 (모노)
          device: micDevice, // 오디오 캡쳐 부분 (null이면 기본 장치 사용)
        );

        await _audioRecorder.start(config, path: _recordingPath!);

        setState(() {
          _isRecording = true;
          _finalWavPath = null; // 새 녹음을 시작하면 이전 경로 숨기기
        });
        _logger.i('[녹음] 녹음 시작됨: 16000Hz, 모노, PCM16');
      } else {
        _logger.w('[녹음] 권한 없음! 녹음을 시작할 수 없습니다.');
      }
    } catch (e) {
      _logger.e('[녹음] 녹음 시작 오류: $e');
    }
  }

  Future<void> _stopRecording() async {
    try {
      final path = await _audioRecorder.stop();
      setState(() {
        _isRecording = false;
      });

      if (path != null) {
        _logger.i('[녹음] 녹음 중지됨. 파일 경로: $path');

        // 파일 크기 확인
        final file = File(path);
        if (await file.exists()) {
          final fileSize = await file.length();
          _logger.i('[녹음] 녹음 파일 크기: ${fileSize ~/ 1024} KB');

          if (fileSize == 0) {
            _logger.w('[녹음] 경고: 파일 크기가 0입니다! 오디오 데이터가 없습니다.');
          }
        } else {
          _logger.e('[녹음] 오류: 녹음 파일이 존재하지 않습니다!');
        }

        // 녹음이 중지되면 저장 여부를 물어봅니다.
        _showSaveDialog(path);
      } else {
        _logger.e('[녹음] 오류: 녹음 경로가 null입니다.');
      }
    } catch (e) {
      _logger.e('[녹음] 녹음 중지 오류: $e');
    }
  }

  // 저장 여부를 묻는 다이얼로그
  void _showSaveDialog(String recordingPath) {
    _logger.d('[다이얼로그] 저장 여부 다이얼로그 표시');
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('녹음 완료'),
          content: const Text('녹음 파일을 저장하시겠습니까?'),
          actions: [
            TextButton(
              onPressed: () {
                _logger.d('[다이얼로그] 사용자가 취소 선택');
                Navigator.of(context).pop();
                // 저장하지 않고 임시 파일 삭제
                File(recordingPath).deleteSync();
                _logger.d('[다이얼로그] 임시 파일 삭제됨: $recordingPath');
              },
              child: const Text('취소'),
            ),
            TextButton(
              onPressed: () {
                _logger.d('[다이얼로그] 사용자가 저장 선택');
                Navigator.of(context).pop();
                // 저장 진행
                _convertAndSavePermanently(recordingPath);
              },
              child: const Text('저장'),
            ),
          ],
        );
      },
    );
  }

  // WAV 헤더 생성 함수
  Uint8List _addWavHeader(Uint8List pcmData, int sampleRate, int numChannels) {
    final int dataSize = pcmData.length;
    final int fileSize = 36 + dataSize;
    final int byteRate = sampleRate * numChannels * 2; // 16-bit = 2 bytes
    final int blockAlign = numChannels * 2;

    final header = ByteData(44);

    // RIFF 청크
    header.setUint8(0, 0x52); // 'R'
    header.setUint8(1, 0x49); // 'I'
    header.setUint8(2, 0x46); // 'F'
    header.setUint8(3, 0x46); // 'F'
    header.setUint32(4, fileSize, Endian.little);
    header.setUint8(8, 0x57); // 'W'
    header.setUint8(9, 0x41); // 'A'
    header.setUint8(10, 0x56); // 'V'
    header.setUint8(11, 0x45); // 'E'

    // fmt 청크
    header.setUint8(12, 0x66); // 'f'
    header.setUint8(13, 0x6D); // 'm'
    header.setUint8(14, 0x74); // 't'
    header.setUint8(15, 0x20); // ' '
    header.setUint32(16, 16, Endian.little); // fmt chunk size
    header.setUint16(20, 1, Endian.little); // audio format (1 = PCM)
    header.setUint16(22, numChannels, Endian.little);
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, byteRate, Endian.little);
    header.setUint16(32, blockAlign, Endian.little);
    header.setUint16(34, 16, Endian.little); // bits per sample

    // data 청크
    header.setUint8(36, 0x64); // 'd'
    header.setUint8(37, 0x61); // 'a'
    header.setUint8(38, 0x74); // 't'
    header.setUint8(39, 0x61); // 'a'
    header.setUint32(40, dataSize, Endian.little);

    // 헤더 + PCM 데이터 합치기
    final wavFile = Uint8List(44 + dataSize);
    wavFile.setRange(0, 44, header.buffer.asUint8List());
    wavFile.setRange(44, 44 + dataSize, pcmData);

    return wavFile;
  }

  // --- WAV 파일 저장 함수 (다운로드 폴더에 직접 저장) ---
  Future<void> _convertAndSavePermanently(String inputPath) async {
    _logger.i('[저장] === 파일 저장 시작 ===');
    _logger.i('[저장] 입력 파일: $inputPath');

    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final finalFileName = 'recording_$timestamp.wav';

    _logger.i('[저장] 최종 파일명: $finalFileName');

    try {
      final inputFile = File(inputPath);
      if (await inputFile.exists()) {
        final fileSize = await inputFile.length();
        _logger.i('[저장] 원본 PCM 파일 크기: ${fileSize ~/ 1024} KB');

        // PCM 데이터 읽기
        final pcmData = await inputFile.readAsBytes();
        _logger.i('[저장] PCM 데이터 읽기 완료');

        // WAV 헤더 추가 (16000Hz, 모노)
        final wavData = _addWavHeader(pcmData, 16000, 1);
        _logger.i('[저장] WAV 헤더 추가 완료! 최종 크기: ${wavData.length ~/ 1024} KB');

        String? savedPath;

        if (Platform.isAndroid) {
          // Android: 다운로드 폴더에 직접 저장 시도
          final downloadPath = '/storage/emulated/0/Download/$finalFileName';
          _logger.i('[저장] Android 다운로드 경로: $downloadPath');

          try {
            final outputFile = File(downloadPath);
            await outputFile.writeAsBytes(wavData);
            savedPath = downloadPath;
            _logger.i('[저장] ✓ 다운로드 폴더에 저장 성공!');
          } catch (e) {
            _logger.e('[저장] ✗ 다운로드 폴더 저장 실패: $e');
            _logger.w('[저장] file_saver로 대체 시도...');

            // 실패 시 file_saver 사용
            savedPath = await FileSaver.instance.saveFile(
              name: finalFileName.replaceAll('.wav', ''),
              bytes: wavData,
              fileExtension: '.wav',
              mimeType: MimeType.other,
            );
          }
        } else {
          // iOS: file_saver 사용
          _logger.i('[저장] iOS: file_saver 사용');
          savedPath = await FileSaver.instance.saveFile(
            name: finalFileName.replaceAll('.wav', ''),
            bytes: wavData,
            fileExtension: '.wav',
            mimeType: MimeType.other,
          );
        }

        if (savedPath != null) {
          _logger.i('[저장] ✓ 최종 저장 완료! 경로: $savedPath');
          setState(() {
            _finalWavPath = savedPath;
          });
        } else {
          _logger.e('[저장] ✗ 저장 실패: savedPath가 null입니다.');
        }

        // 임시 파일 삭제
        _logger.d('[정리] 임시 파일 삭제 중...');
        if (await inputFile.exists()) {
          await inputFile.delete();
          _logger.d('[정리] 임시 파일 삭제됨: $inputPath');
        }
        _logger.i('[저장] === 저장 완료 ===');
      } else {
        _logger.e('[저장] ✗ 오류: 입력 파일이 존재하지 않습니다!');
      }
    } catch (e) {
      _logger.e('[저장] ✗ 오류 발생: $e');
    }
  }

  // --- 오디오 재생 함수 ---
  Future<void> _playRecording() async {
    _logger.i('[재생] 재생 시도 중...');
    _logger.i('[재생] 파일 경로: $_finalWavPath');

    if (_finalWavPath != null) {
      final file = File(_finalWavPath!);
      if (await file.exists()) {
        final fileSize = await file.length();
        _logger.i('[재생] 파일 존재 확인 ✓, 크기: ${fileSize ~/ 1024} KB');

        try {
          await _audioPlayer.setFilePath(_finalWavPath!);
          _audioPlayer.play();
          _logger.i('[재생] ✓ 재생 시작됨');
        } catch (e) {
          _logger.e('[재생] ✗ 재생 오류: $e');
        }
      } else {
        _logger.e('[재생] ✗ 파일이 존재하지 않습니다: $_finalWavPath');
      }
    } else {
      _logger.e('[재생] ✗ 저장된 파일 경로가 없습니다.');
    }
  }

  @override
  void dispose() {
    _audioRecorder.dispose();
    _audioPlayer.dispose(); // 오디어 재생 플레이어 인스턴스 dispose
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('음성 녹음'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              _isRecording ? '녹음 중...' : '녹음 대기 중',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SizedBox(height: 20),
            if (_finalWavPath != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20.0),
                child: Column(
                  children: [
                    Text(
                      '파일이 영구적으로 저장되었습니다:\n$_finalWavPath',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 20),
                    ElevatedButton.icon(
                      onPressed: _playRecording,
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('녹음 듣기'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _isRecording ? _stopRecording : _startRecording,
        tooltip: _isRecording ? '녹음 중지' : '녹음 시작',
        child: Icon(_isRecording ? Icons.stop : Icons.mic),
      ),
    );
  }
}
