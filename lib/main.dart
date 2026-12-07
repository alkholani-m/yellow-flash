import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'shuriken_progress.dart';
import 'transfer_engine.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const YellowFlashApp());
}

class YellowFlashApp extends StatelessWidget {
  const YellowFlashApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'الوميض الأصفر',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0B0B0E),
        primaryColor: const Color(0xFFFFD600),
      ),
      home: const Directionality(
        textDirection: TextDirection.rtl,
        child: HomeScreen(),
      ),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final YellowFlashEngine _engine = YellowFlashEngine();

  String _statusMessage = 'جاهز للانتقال الآني بسرعة البرق';
  Map<String, dynamic>? _receiverQrData;
  Map<String, dynamic>? _connectedTarget;
  List<File> _selectedFiles = [];
  TransferProgress? _currentProgress;
  bool _isScanning = false;
  bool _isSending = false;

  @override
  void initState() {
    super.initState();
    _requestAllPermissions();

    _engine.statusStream.listen((msg) {
      if (mounted) setState(() => _statusMessage = msg);
    });

    _engine.progressStream.listen((prog) {
      if (mounted) {
        setState(() {
          _currentProgress = prog;
          if (prog.isCompleted) {
            _isSending = false;
          }
        });
      }
    });
  }

  Future<void> _requestAllPermissions() async {
    await [
      Permission.camera,
      Permission.location,
      Permission.storage,
      Permission.manageExternalStorage,
      Permission.nearbyWifiDevices,
    ].request();
  }

  /// تفعيل وضع الاستقبال وعرض الباركود
  Future<void> _activateReceiveMode() async {
    setState(() {
      _isScanning = false;
      _connectedTarget = null;
      _statusMessage = 'جاري توليد ختم الوميض الأصفر...';
    });

    try {
      final qrMap = await _engine.startReceiverServer();
      setState(() {
        _receiverQrData = qrMap;
        _statusMessage = 'امسح الباركود من هاتف المرسل للبدء فوراً';
      });
    } catch (e) {
      setState(() {
        _statusMessage = 'تأكد من تفعيل الموقع والواي فاي: $e';
      });
    }
  }

  /// تفعيل وضع الإرسال وفتح ماسح الباركود
  void _activateSendMode() {
    _engine.stopAll();
    setState(() {
      _receiverQrData = null;
      _connectedTarget = null;
      _selectedFiles = [];
      _isScanning = true;
      _statusMessage = 'وجّه الكاميرا نحو باركود المستقبِل';
    });
  }

  /// معالجة قراءة الباركود والاتصال التلقائي
  Future<void> _onQrDetected(BarcodeCapture capture) async {
    if (!_isScanning) return;
    final rawValue = capture.barcodes.firstOrNull?.rawValue;
    if (rawValue == null) return;

    try {
      final Map<String, dynamic> data = jsonDecode(rawValue);
      if (data.containsKey('ip') && data.containsKey('port')) {
        setState(() {
          _isScanning = false;
          _statusMessage = 'تم التقاط الختم! جاري الربط...';
        });

        bool connected = await _engine.connectToReceiver(data);
        if (connected && mounted) {
          setState(() {
            _connectedTarget = data;
          });
          await _pickFiles();
        }
      }
    } catch (_) {
      // تجاهل أي باركود غير تابع للتطبيق
    }
  }

  /// اختيار الملفات للإرسال
  Future<void> _pickFiles() async {
    FilePickerResult? result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.any,
    );

    if (result != null && result.paths.isNotEmpty) {
      setState(() {
        _selectedFiles = result.paths
            .where((p) => p != null)
            .map((p) => File(p!))
            .toList();
        _statusMessage = 'تم تحديد ${_selectedFiles.length} ملفات - اضغط إرسال';
      });
    }
  }

  /// بدء الإرسال الفعلي
  Future<void> _startSending() async {
    if (_connectedTarget == null || _selectedFiles.isEmpty) return;

    setState(() {
      _isSending = true;
      _statusMessage = 'انطلق الوميض الأصفر!';
    });

    await _engine.sendFiles(
      _connectedTarget!['ip'],
      _connectedTarget!['port'],
      _selectedFiles,
    );
  }

  @override
  void dispose() {
    _engine.stopAll();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 1. صورة ميناتو الفخمة في الخلفية
          Image.asset(
            'assets/images/minato_bg.jpg',
            fit: BoxFit.cover,
            errorBuilder: (context, error, stackTrace) {
              return Container(
                decoration: const BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment(0, -0.3),
                    radius: 1.2,
                    colors: [Color(0xFF2B2400), Color(0xFF0B0B0E)],
                  ),
                ),
              );
            },
          ),

          // 2. تدرج لوني يحافظ على وضوح صورة ميناتو في الأعلى ويبرز الأزرار في الأسفل
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.0, 0.45, 0.85, 1.0],
                colors: [
                  Colors.black.withOpacity(0.25),
                  Colors.black.withOpacity(0.45),
                  const Color(0xFF0B0B0E).withOpacity(0.92),
                  const Color(0xFF0B0B0E),
                ],
              ),
            ),
          ),

          // 3. محتوى الشاشة التفاعلي
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Column(
                children: [
                  // العنوان العلوي
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.bolt, color: Color(0xFFFFD600), size: 30),
                          SizedBox(width: 6),
                          Text(
                            'الوميض الأصفر',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFFFFD600),
                              letterSpacing: 0.5,
                            ),
                          ),
                        ],
                      ),
                      if (_receiverQrData != null ||
                          _isScanning ||
                          _connectedTarget != null)
                        IconButton(
                          onPressed: () {
                            _engine.stopAll();
                            setState(() {
                              _receiverQrData = null;
                              _isScanning = false;
                              _connectedTarget = null;
                              _selectedFiles = [];
                              _currentProgress = null;
                              _statusMessage = 'جاهز للانتقال الآني بسرعة البرق';
                            });
                          },
                          icon: const Icon(Icons.close, color: Colors.white70),
                        ),
                    ],
                  ),

                  const Spacer(),

                  // منطقة عرض الباركود للمستقبل
                  if (_receiverQrData != null)
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: const Color(0xFF141419).withOpacity(0.95),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                            color: const Color(0xFFFFD600), width: 2),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFFFFD600).withOpacity(0.25),
                            blurRadius: 24,
                          ),
                        ],
                      ),
                      child: Column(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: QrImageView(
                              data: jsonEncode(_receiverQrData),
                              version: QrVersions.auto,
                              size: 200.0,
                              eyeStyle: const QrEyeStyle(
                                eyeShape: QrEyeShape.square,
                                color: Colors.black,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'ختم الانتقال الآني نشط',
                            style: TextStyle(
                              color: Color(0xFFFFD600),
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                        ],
                      ),
                    ),

                  // منطقة الكاميرا لمسح الباركود
                  if (_isScanning)
                    Container(
                      height: 260,
                      width: 260,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                            color: const Color(0xFFFFD600), width: 3),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: MobileScanner(
                        onDetect: _onQrDetected,
                      ),
                    ),

                  // منطقة الملفات المحددة وزر الإرسال
                  if (_connectedTarget != null && !_isScanning)
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFF141419).withOpacity(0.92),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'الملفات المحددة: ${_selectedFiles.length}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                ),
                              ),
                              TextButton.icon(
                                onPressed: _isSending ? null : _pickFiles,
                                icon: const Icon(Icons.add_circle_outline,
                                    color: Color(0xFFFFD600)),
                                label: const Text(
                                  'تحديد ملفات',
                                  style: TextStyle(color: Color(0xFFFFD600)),
                                ),
                              ),
                            ],
                          ),
                          if (_selectedFiles.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            SizedBox(
                              width: double.infinity,
                              height: 52,
                              child: ElevatedButton.icon(
                                onPressed: _isSending ? null : _startSending,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFFFFD600),
                                  foregroundColor: Colors.black,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                icon: const Icon(Icons.flash_on, size: 26),
                                label: const Text(
                                  'إرسال الآن بسرعة البرق',
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),

                  const SizedBox(height: 16),

                  // شريط تقدم الشوريكين المتحرك أثناء النقل
                  if (_currentProgress != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: ShurikenProgressBar(
                        progress: _currentProgress!.progress,
                        speedMBps: _currentProgress!.speedMBps,
                        fileName: _currentProgress!.fileName,
                      ),
                    ),

                  // شريط الحالة
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _statusMessage,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                      ),
                    ),
                  ),

                  const SizedBox(height: 18),

                  // أزرار التحكم الرئيسية (إرسال / استقبال)
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 58,
                          child: ElevatedButton.icon(
                            onPressed: _activateSendMode,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFFFD600),
                              foregroundColor: Colors.black,
                              elevation: 8,
                              shadowColor:
                                  const Color(0xFFFFD600).withOpacity(0.5),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                            icon: const Icon(Icons.qr_code_scanner, size: 26),
                            label: const Text(
                              'إرسال',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: SizedBox(
                          height: 58,
                          child: OutlinedButton.icon(
                            onPressed: _activateReceiveMode,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFFFD600),
                              side: const BorderSide(
                                  color: Color(0xFFFFD600), width: 2),
                              backgroundColor: Colors.black.withOpacity(0.65),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                            icon: const Icon(Icons.qr_code_2, size: 26),
                            label: const Text(
                              'استقبال',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}