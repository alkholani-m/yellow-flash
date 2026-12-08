import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:path_provider/path_provider.dart';

class TransferProgress {
  final String fileName;
  final double progress; // 0.0 to 1.0
  final double speedMBps;
  final int transferredBytes;
  final int totalBytes;
  final bool isCompleted;

  TransferProgress({
    required this.fileName,
    required this.progress,
    required this.speedMBps,
    required this.transferredBytes,
    required this.totalBytes,
    this.isCompleted = false,
  });
}

class YellowFlashEngine {
  static const MethodChannel _channel =
      MethodChannel('com.alkawlani.yellow_flash/network');
  static const int defaultPort = 45454;
  static const int optimalChunkSize = 524288; // 512KB

  ServerSocket? _serverSocket;
  Socket? _clientSocket;

  final StreamController<TransferProgress> _progressController =
      StreamController<TransferProgress>.broadcast();
  Stream<TransferProgress> get progressStream => _progressController.stream;

  final StreamController<String> _statusController =
      StreamController<String>.broadcast();
  Stream<String> get statusStream => _statusController.stream;

  Future<String?> getLocalIpAddress() async {
    try {
      final info = NetworkInfo();
      return await info.getWifiIP();
    } catch (_) {
      return null;
    }
  }

  Future startReceiverServer() async {
    await stopAll();
    _serverSocket = await ServerSocket.bind(InternetAddress.anyIPv4, defaultPort);
    _listenForIncomingFiles();

    String? currentIp = await getLocalIpAddress();
    if (currentIp != null && currentIp.isNotEmpty && currentIp != '0.0.0.0') {
      return {
        'mode': 'same_wifi',
        'ip': currentIp,
        'port': defaultPort,
      };
    }

    final Map<dynamic, dynamic> hotspotData =
        await _channel.invokeMethod('startLocalHotspot');
    return {
      'mode': 'hotspot',
      'ssid': hotspotData['ssid'],
      'password': hotspotData['password'],
      'ip': hotspotData['ip'] ?? '192.168.43.1',
      'port': defaultPort,
    };
  }

  void _listenForIncomingFiles() {
    _serverSocket?.listen((Socket client) {
      _statusController.add('تم ربط الختم! جاري استقبال البيانات بأقصى سرعة...');
      _handleIncomingClient(client);
    });
  }

  void _handleIncomingClient(Socket client) {
    client.setOption(SocketOption.tcpNoDelay, true);

    List<int> headerBuffer = [];
    bool headerParsed = false;
    String fileName = 'received_file';
    int fileSize = 0;
    int receivedBytes = 0;
    IOSink? fileSink;
    Stopwatch stopwatch = Stopwatch();
    int lastUiUpdateMs = 0;
    bool completionSent = false;

    final BytesBuilder writeBuffer = BytesBuilder(copy: false);

    client.listen(
      (Uint8List data) async {
        int offset = 0;

        if (!headerParsed) {
          int newlineIndex = data.indexOf(10); // '\n'
          if (newlineIndex != -1) {
            headerBuffer.addAll(data.sublist(0, newlineIndex));
            String headerJson = utf8.decode(headerBuffer);
            Map<String, dynamic> meta = jsonDecode(headerJson);
            fileName = meta['name'];
            fileSize = meta['size'];

            Directory saveDir = await _getDownloadDirectory();
            String savePath = '${saveDir.path}/$fileName';
            if (File(savePath).existsSync()) {
              savePath =
                  '${saveDir.path}/${DateTime.now().millisecondsSinceEpoch}_$fileName';
            }

            fileSink = File(savePath).openWrite();
            headerParsed = true;
            offset = newlineIndex + 1;
            stopwatch.start();
          } else {
            headerBuffer.addAll(data);
            return;
          }
        }

        if (headerParsed && offset < data.length) {
          Uint8List fileChunk =
              offset == 0 ? data : Uint8List.sublistView(data, offset);

          writeBuffer.add(fileChunk);
          receivedBytes += fileChunk.length;

          if (writeBuffer.length >= optimalChunkSize || receivedBytes >= fileSize) {
            fileSink?.add(writeBuffer.takeBytes());
          }

          final int nowMs = stopwatch.elapsedMilliseconds;
          final bool isDone = receivedBytes >= fileSize;

          if (isDone || (nowMs - lastUiUpdateMs) >= 100) {
            lastUiUpdateMs = nowMs;
            double elapsedSec = nowMs / 1000.0;
            double speedMBps = elapsedSec > 0
                ? (receivedBytes / (1024 * 1024)) / elapsedSec
                : 0;
            double progress =
                fileSize > 0 ? (receivedBytes / fileSize).clamp(0.0, 1.0) : 0.0;

            _progressController.add(TransferProgress(
              fileName: fileName,
              progress: progress,
              speedMBps: speedMBps,
              transferredBytes: receivedBytes,
              totalBytes: fileSize,
              isCompleted: isDone,
            ));
          }

          if (isDone && !completionSent) {
            completionSent = true;
            if (writeBuffer.isNotEmpty) {
              fileSink?.add(writeBuffer.takeBytes());
            }
            await fileSink?.flush();
            await fileSink?.close();
            fileSink = null;
            stopwatch.stop();

            try {
              client.write('OK\n');
              await client.flush();
            } catch (_) {}

            _statusController.add('اكتمل الانتقال الآني! تم حفظ: $fileName');
          }
        }
      },
      onError: (e) {
        fileSink?.close();
        _statusController.add('حدث انقطاع أثناء الاستقبال: $e');
      },
      onDone: () async {
        await fileSink?.close();
      },
    );
  }

  Future<bool> connectToReceiver(Map<String, dynamic> qrData) async {
    try {
      String mode = qrData['mode'] ?? 'same_wifi';
      if (mode == 'hotspot') {
        _statusController.add('جاري تفعيل ختم الاتصال بالشبكة...');
        await _channel.invokeMethod('connectToWifi', {
          'ssid': qrData['ssid'],
          'password': qrData['password'],
        });
        await Future.delayed(const Duration(seconds: 2));
      }
      _statusController.add('تم الاتصال بنجاح! اختر الملفات للإرسال');
      return true;
    } catch (e) {
      _statusController.add('فشل الاتصال: $e');
      return false;
    }
  }

  Future<void> sendFiles(
      String targetIp, int port, List<File> files) async {
    for (File file in files) {
      if (!file.existsSync()) continue;

      String fileName = file.uri.pathSegments.last;
      int fileSize = await file.length();

      Socket socket = await Socket.connect(targetIp, port,
          timeout: const Duration(seconds: 10));
      socket.setOption(SocketOption.tcpNoDelay, true);
      _clientSocket = socket;

      final Completer<void> ackCompleter = Completer<void>();
      socket.listen(
        (Uint8List response) {
          if (!ackCompleter.isCompleted &&
              utf8.decode(response, allowMalformed: true).contains('OK')) {
            ackCompleter.complete();
          }
        },
        onDone: () {
          if (!ackCompleter.isCompleted) ackCompleter.complete();
        },
        onError: (_) {
          if (!ackCompleter.isCompleted) ackCompleter.complete();
        },
      );

      String header = '${jsonEncode({'name': fileName, 'size': fileSize})}\n';
      socket.add(utf8.encode(header));

      int sentBytes = 0;
      int bytesSinceLastFlush = 0;
      int lastUiUpdateMs = 0;
      const int flushThreshold = 2 * 1024 * 1024;
      Stopwatch stopwatch = Stopwatch()..start();

      final RandomAccessFile raf = await file.open(mode: FileMode.read);
      try {
        while (sentBytes < fileSize) {
          final Uint8List chunk = await raf.read(optimalChunkSize);
          if (chunk.isEmpty) break;

          socket.add(chunk);
          sentBytes += chunk.length;
          bytesSinceLastFlush += chunk.length;

          if (bytesSinceLastFlush >= flushThreshold) {
            await socket.flush();
            bytesSinceLastFlush = 0;
          }

          final int nowMs = stopwatch.elapsedMilliseconds;
          if ((nowMs - lastUiUpdateMs) >= 100) {
            lastUiUpdateMs = nowMs;
            double elapsedSec = nowMs / 1000.0;
            double speedMBps =
                elapsedSec > 0 ? (sentBytes / (1024 * 1024)) / elapsedSec : 0;
            double progress = fileSize > 0
                ? ((sentBytes / fileSize) * 0.98).clamp(0.0, 0.98)
                : 0.0;

            _progressController.add(TransferProgress(
              fileName: fileName,
              progress: progress,
              speedMBps: speedMBps,
              transferredBytes: sentBytes,
              totalBytes: fileSize,
              isCompleted: false,
            ));
          }
        }
      } finally {
        await raf.close();
      }

      await socket.flush();
      _statusController.add('بانتظار تأكيد حفظ الملف في هاتف المستقبِل...');

      await ackCompleter.future.timeout(
        const Duration(seconds: 60),
        onTimeout: () {},
      );

      stopwatch.stop();
      double totalSec = stopwatch.elapsedMilliseconds / 1000.0;
      double finalSpeed =
          totalSec > 0 ? (fileSize / (1024 * 1024)) / totalSec : 0;

      _progressController.add(TransferProgress(
        fileName: fileName,
        progress: 1.0,
        speedMBps: finalSpeed,
        transferredBytes: fileSize,
        totalBytes: fileSize,
        isCompleted: true,
      ));

      await socket.close();
    }
    _statusController.add('تم إرسال وحفظ جميع الملفات بنجاح!');
  }

  Future<Directory> _getDownloadDirectory() async {
    Directory dir = Directory('/storage/emulated/0/Download/YellowFlash');
    if (!dir.existsSync()) {
      try {
        dir.createSync(recursive: true);
        return dir;
      } catch (_) {
        final extDir = await getExternalStorageDirectory();
        return extDir ?? await getApplicationDocumentsDirectory();
      }
    }
    return dir;
  }

  Future<void> stopAll() async {
    try {
      await _clientSocket?.close();
      await _serverSocket?.close();
      await _channel.invokeMethod('stopLocalHotspot');
      await _channel.invokeMethod('disconnectWifi');
    } catch (_) {}
  }
}