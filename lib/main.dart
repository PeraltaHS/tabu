import 'dart:async';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:speech_to_text/speech_recognition_result.dart';

void main() {
  runApp(const TabuApp());
}

class TabuApp extends StatelessWidget {
  const TabuApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TABU',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF00E5FF),
          secondary: Color(0xFF7C4DFF),
          surface: Color(0xFF0D0D0D),
          onPrimary: Colors.black,
          onSurface: Colors.white,
        ),
        scaffoldBackgroundColor: const Color(0xFF0A0A0A),
        useMaterial3: true,
      ),
      home: const TabuHome(),
    );
  }
}

class TabuHome extends StatefulWidget {
  const TabuHome({super.key});

  @override
  State<TabuHome> createState() => _TabuHomeState();
}

enum _VoicePhase { idle, wakeWord, command }

class _TabuHomeState extends State<TabuHome> with TickerProviderStateMixin {
  static const String _baseUrl = 'http://10.209.248.32';

  final SpeechToText _speech = SpeechToText();

  bool _lampOn = false;
  _VoicePhase _phase = _VoicePhase.idle;
  bool _speechAvailable = false;
  bool _loading = false;
  bool _switchingToCommand = false;
  bool _startingListen = false;
  String _statusMsg = 'Toque no mic para ativar';
  String _lastWords = '';
  String _speechDebug = 'voz ainda nao iniciou';
  String _localeId = 'pt_BR';
  double _soundLevel = 0;

  double? _temp;
  double? _umid;
  Timer? _climaTimer;

  late AnimationController _pulseController;
  late AnimationController _glowController;
  late Animation<double> _pulseAnim;
  late Animation<double> _glowAnim;

  bool get _active => _phase != _VoicePhase.idle;

  @override
  void initState() {
    super.initState();

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);

    _glowController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat(reverse: true);

    _pulseAnim = Tween<double>(begin: 0.95, end: 1.05).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    _glowAnim = Tween<double>(begin: 0.3, end: 1.0).animate(
      CurvedAnimation(parent: _glowController, curve: Curves.easeInOut),
    );

    _initSpeech();
    _fetchClima();
    _climaTimer = Timer.periodic(const Duration(seconds: 10), (_) => _fetchClima());
  }

  Future<void> _fetchClima() async {
    try {
      final response = await http
          .get(Uri.parse('$_baseUrl/clima'))
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final data = response.body;
        final tempMatch = RegExp(r'"temp":([\d.]+)').firstMatch(data);
        final umidMatch = RegExp(r'"umid":([\d.]+)').firstMatch(data);
        if (mounted && tempMatch != null && umidMatch != null) {
          setState(() {
            _temp = double.tryParse(tempMatch.group(1)!);
            _umid = double.tryParse(umidMatch.group(1)!);
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _initSpeech() async {
    if (!mounted) return;
    setState(() => _speechDebug = 'pedindo permissao...');

    final micPermission = await Permission.microphone.request();
    if (!mounted) return;
    setState(() => _speechDebug = 'perm: ${micPermission.name}');

    if (!micPermission.isGranted) {
      setState(() {
        _speechAvailable = false;
        _statusMsg = 'Permissao do microfone negada';
      });
      return;
    }

    setState(() => _speechDebug = 'iniciando speech...');

    bool available = false;
    try {
      available = await _speech.initialize(
        onStatus: _onSpeechStatus,
        onError: (e) {
          if (!mounted) return;
          setState(() => _speechDebug = 'erro: ${e.errorMsg}');
          final silentRestart = e.errorMsg.contains('busy') ||
              e.errorMsg.contains('client') ||
              e.errorMsg.contains('error_client') ||
              e.errorMsg.contains('timeout') ||
              e.errorMsg.contains('no_match') ||
              e.errorMsg.contains('no-match');
          if (silentRestart) {
            Future.delayed(const Duration(milliseconds: 600), () {
              if (mounted && _phase != _VoicePhase.idle) _listenForWakeWord();
            });
          } else {
            setState(() => _statusMsg = 'Erro: ${e.errorMsg}');
            Future.delayed(const Duration(seconds: 2), () {
              if (mounted && _phase != _VoicePhase.idle) _listenForWakeWord();
            });
          }
        },
        options: [SpeechToText.androidIntentLookup],
        debugLogging: true,
      ).timeout(const Duration(seconds: 8), onTimeout: () => false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _speechAvailable = false;
        _statusMsg = 'Falha ao iniciar voz';
        _speechDebug = 'exception: $e';
      });
      return;
    }

    if (!mounted) return;
    if (!available) {
      setState(() {
        _speechAvailable = false;
        _statusMsg = 'Reconhecimento de voz indisponivel';
        _speechDebug = 'initialize retornou false';
      });
      return;
    }

    final locales = await _speech.locales();
    final systemLocale = await _speech.systemLocale();
    final hasPtBr = locales.any((locale) => locale.localeId == 'pt_BR');
    final nextLocale = hasPtBr ? 'pt_BR' : (systemLocale?.localeId ?? 'pt_BR');

    if (!mounted) return;
    setState(() {
      _speechAvailable = true;
      _localeId = nextLocale;
      _speechDebug = 'idioma: $_localeId';
    });
    _startWakeWordMode();
  }

  void _startWakeWordMode() {
    setState(() {
      _phase = _VoicePhase.wakeWord;
      _statusMsg = 'Aguardando "TABU"...';
      _lastWords = '';
    });
    _listenForWakeWord();
  }

  void _onSpeechStatus(String status) {
    if (!mounted) return;
    setState(() => _speechDebug = 'status: $status');
    if (status == 'done' || status == 'notListening') {
      if (_switchingToCommand) return;

      if (_phase == _VoicePhase.wakeWord) {
        _listenForWakeWord();
      } else if (_phase == _VoicePhase.command) {
        // Timeout sem comando â€” volta pro wake word
        setState(() {
          _phase = _VoicePhase.wakeWord;
          _statusMsg = 'Aguardando "TABU"...';
        });
        _listenForWakeWord();
      }
    }
  }

  Future<void> _listenForWakeWord() async {
    if (_phase == _VoicePhase.idle || !_speechAvailable) return;
    if (_speech.isListening || _startingListen) return;
    _startingListen = true;
    await Future.delayed(const Duration(milliseconds: 350));
    if (_phase == _VoicePhase.idle || !mounted) {
      _startingListen = false;
      return;
    }

    try {
      final started = await _speech.listen(
        onResult: _onSpeechResult,
        onSoundLevelChange: _onSoundLevelChange,
        listenOptions: SpeechListenOptions(
          localeId: _localeId,
          partialResults: true,
          listenFor: const Duration(seconds: 8),
          pauseFor: const Duration(seconds: 2),
          listenMode: ListenMode.confirmation,
        ),
      );
      if (mounted && started != true) {
        setState(() => _speechDebug = 'listen nao iniciou');
      }
    } catch (e) {
      if (mounted) setState(() => _speechDebug = 'listen falhou: $e');
    } finally {
      _startingListen = false;
    }
  }

  Future<void> _listenForCommand() async {
    if (!_speechAvailable) return;
    _switchingToCommand = true;
    if (_speech.isListening) await _speech.stop();
    await Future.delayed(const Duration(milliseconds: 150));
    if (!mounted) {
      _switchingToCommand = false;
      return;
    }

    final started = await _speech.listen(
      onResult: _onSpeechResult,
      onSoundLevelChange: _onSoundLevelChange,
      listenOptions: SpeechListenOptions(
        localeId: _localeId,
        partialResults: true,
        listenFor: const Duration(seconds: 6),
        pauseFor: const Duration(seconds: 2),
        listenMode: ListenMode.confirmation,
      ),
    );
    _switchingToCommand = false;
    if (mounted && started != true) {
      setState(() => _speechDebug = 'listen comando nao iniciou');
    }
  }

  void _onSoundLevelChange(double level) {
    if (!mounted) return;
    setState(() => _soundLevel = level);
  }

  void _onSpeechResult(SpeechRecognitionResult result) {
    final words = _normalizeWords(result.recognizedWords);
    if (!mounted) return;
    setState(() => _lastWords = result.recognizedWords);

    if (_phase == _VoicePhase.wakeWord) {
      final isWake = words.contains('tabu') ||
          words.contains('ta bu') ||
          words.contains('tab') ||
          words.contains('taboo') ||
          words.contains('tambem') ||
          words.contains('ta bom') ||
          words.contains('tÃ¡bua') ||
          words.contains('tabua') ||
          words.contains('tatu') ||
          words.contains('cabo');
      if (isWake) {
        final desligar = _hasTurnOffCommand(words);
        final ligar = _hasTurnOnCommand(words);
        if (desligar || ligar) {
          _sendCommand(ligar && !desligar);
          return;
        }

        setState(() {
          _phase = _VoicePhase.command;
          _statusMsg = 'Diga: LIGAR ou DESLIGAR';
          _lastWords = result.recognizedWords;
        });
        _listenForCommand();
      }
    } else if (_phase == _VoicePhase.command) {
      final desligar = _hasTurnOffCommand(words);
      final ligar = _hasTurnOnCommand(words);

      if (desligar) {
        _sendCommand(false);
        setState(() {
          _phase = _VoicePhase.wakeWord;
          _statusMsg = 'Aguardando "TABU"...';
        });
      } else if (ligar) {
        _sendCommand(true);
        setState(() {
          _phase = _VoicePhase.wakeWord;
          _statusMsg = 'Aguardando "TABU"...';
        });
      }
    }
  }

  bool _hasTurnOnCommand(String words) {
    return words.contains('ligar') ||
        words.contains('liga') ||
        words.contains('acender') ||
        words.contains('acende');
  }

  bool _hasTurnOffCommand(String words) {
    return words.contains('desligar') ||
        words.contains('desliga') ||
        words.contains('apagar') ||
        words.contains('apaga');
  }

  String _normalizeWords(String value) {
    return value
        .toLowerCase()
        .replaceAll(RegExp(r'[\u00e1\u00e0\u00e2\u00e3\u00e4]'), 'a')
        .replaceAll(RegExp(r'[\u00e9\u00e8\u00ea\u00eb]'), 'e')
        .replaceAll(RegExp(r'[\u00ed\u00ec\u00ee\u00ef]'), 'i')
        .replaceAll(RegExp(r'[\u00f3\u00f2\u00f4\u00f5\u00f6]'), 'o')
        .replaceAll(RegExp(r'[\u00fa\u00f9\u00fb\u00fc]'), 'u')
        .replaceAll('\u00e7', 'c');
  }

  Future<void> _sendCommand(bool turnOn) async {
    setState(() => _loading = true);
    final cmd = turnOn ? 'ligar' : 'desligar';
    try {
      final response = await http
          .get(Uri.parse('$_baseUrl/voz?cmd=$cmd'))
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        setState(() {
          _lampOn = turnOn;
          _statusMsg = turnOn ? 'LÃ¢mpada LIGADA' : 'LÃ¢mpada DESLIGADA';
        });
      } else {
        setState(() => _statusMsg = 'Erro HTTP: ${response.statusCode}');
      }
    } on TimeoutException {
      setState(() => _statusMsg = 'Timeout â€” ESP32 nÃ£o respondeu');
    } catch (_) {
      setState(() => _statusMsg = 'Sem conexÃ£o com ESP32');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggleVoice() async {
    if (!_speechAvailable) {
      setState(() => _statusMsg = 'Reconhecimento de voz indisponÃ­vel');
      return;
    }
    if (_active) {
      await _speech.stop();
      setState(() {
        _phase = _VoicePhase.idle;
        _statusMsg = 'Pausado â€” toque para reativar';
        _lastWords = '';
      });
    } else {
      _startWakeWordMode();
    }
  }

  @override
  void dispose() {
    _climaTimer?.cancel();
    _pulseController.dispose();
    _glowController.dispose();
    _speech.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lampColor =
        _lampOn ? const Color(0xFFFFE066) : const Color(0xFF333333);
    final accentColor =
        _lampOn ? const Color(0xFFFFE066) : const Color(0xFF00E5FF);

    final micColor = _phase == _VoicePhase.command
        ? const Color(0xFFFFE066)
        : const Color(0xFF7C4DFF);

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'TABU',
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 12,
                      color: accentColor,
                      shadows: [
                        Shadow(
                          color: accentColor.withValues(alpha: 0.8),
                          blurRadius: 20,
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 16),

              Container(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  color: const Color(0xFF0D1F0D),
                  border: Border.all(color: const Color(0xFF1A4D1A)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    Column(
                      children: [
                        Text(
                          _temp != null ? '${_temp!.toStringAsFixed(1)}°C' : '--°C',
                          style: const TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF34D399),
                          ),
                        ),
                        const Text('Temperatura', style: TextStyle(fontSize: 11, color: Color(0xFF6B7280))),
                      ],
                    ),
                    Container(width: 1, height: 40, color: const Color(0xFF1A4D1A)),
                    Column(
                      children: [
                        Text(
                          _umid != null ? '${_umid!.toStringAsFixed(1)}%' : '--%',
                          style: const TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF34D399),
                          ),
                        ),
                        const Text('Umidade', style: TextStyle(fontSize: 11, color: Color(0xFF6B7280))),
                      ],
                    ),
                  ],
                ),
              ),

              const Spacer(),

              AnimatedBuilder(
                animation: _glowAnim,
                builder: (_, __) {
                  return Container(
                    width: 200,
                    height: 200,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF111111),
                      boxShadow: _lampOn
                          ? [
                              BoxShadow(
                                color: lampColor
                                    .withValues(alpha: 0.4 * _glowAnim.value),
                                blurRadius: 80,
                                spreadRadius: 20,
                              ),
                              BoxShadow(
                                color: lampColor.withValues(alpha: 0.2),
                                blurRadius: 40,
                                spreadRadius: 5,
                              ),
                            ]
                          : [],
                    ),
                    child: Icon(
                      _lampOn ? Icons.light : Icons.light_outlined,
                      size: 100,
                      color: _lampOn ? lampColor : const Color(0xFF444444),
                    ),
                  );
                },
              ),

              const SizedBox(height: 32),

              AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                child: Text(
                  _lampOn ? 'LIGADA' : 'DESLIGADA',
                  key: ValueKey(_lampOn),
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 6,
                    color: accentColor,
                  ),
                ),
              ),

              const SizedBox(height: 48),

              GestureDetector(
                onTap: _loading ? null : () => _sendCommand(!_lampOn),
                child: AnimatedBuilder(
                  animation: _pulseAnim,
                  builder: (_, child) => Transform.scale(
                    scale: _loading ? 1.0 : _pulseAnim.value,
                    child: child,
                  ),
                  child: Container(
                    width: 160,
                    height: 160,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: _lampOn
                            ? [
                                const Color(0xFF665500),
                                const Color(0xFF1A1400)
                              ]
                            : [
                                const Color(0xFF003344),
                                const Color(0xFF000D11)
                              ],
                      ),
                      border: Border.all(
                        color: accentColor.withValues(alpha: 0.6),
                        width: 2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: accentColor.withValues(alpha: 0.3),
                          blurRadius: 30,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                    child: _loading
                        ? Center(
                            child: CircularProgressIndicator(
                              color: accentColor,
                              strokeWidth: 2,
                            ),
                          )
                        : Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.power_settings_new,
                                size: 52,
                                color: accentColor,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                _lampOn ? 'DESLIGAR' : 'LIGAR',
                                style: TextStyle(
                                  fontSize: 11,
                                  letterSpacing: 3,
                                  fontWeight: FontWeight.bold,
                                  color: accentColor.withValues(alpha: 0.8),
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              ),

              const Spacer(),

              // Status box
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: const Color(0xFF111111),
                  border: Border.all(
                    color: _phase == _VoicePhase.command
                        ? const Color(0xFFFFE066).withValues(alpha: 0.4)
                        : _phase == _VoicePhase.wakeWord
                            ? const Color(0xFF7C4DFF).withValues(alpha: 0.4)
                            : const Color(0xFF222222),
                  ),
                ),
                child: Column(
                  children: [
                    Text(
                      _statusMsg,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: _phase == _VoicePhase.command
                            ? const Color(0xFFFFE066)
                            : _phase == _VoicePhase.wakeWord
                                ? const Color(0xFF7C4DFF)
                                : const Color(0xFF888888),
                        fontSize: 13,
                        letterSpacing: 0.5,
                        fontWeight: _active
                            ? FontWeight.bold
                            : FontWeight.normal,
                      ),
                    ),
                    if (_lastWords.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        '"$_lastWords"',
                        style: const TextStyle(
                          color: Color(0xFF00E5FF),
                          fontSize: 12,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      '$_speechDebug | som ${_soundLevel.toStringAsFixed(1)}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xFF666666),
                        fontSize: 10,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 20),

              // Mic button
              GestureDetector(
                onTap: _toggleVoice,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _active
                        ? micColor.withValues(alpha: 0.2)
                        : const Color(0xFF111111),
                    border: Border.all(
                      color: _active ? micColor : const Color(0xFF333333),
                      width: 2,
                    ),
                    boxShadow: _active
                        ? [
                            BoxShadow(
                              color: micColor.withValues(alpha: 0.4),
                              blurRadius: 20,
                              spreadRadius: 2,
                            ),
                          ]
                        : [],
                  ),
                  child: Icon(
                    _active ? Icons.mic : Icons.mic_none,
                    color: _active ? micColor : const Color(0xFF555555),
                    size: 30,
                  ),
                ),
              ),

              const SizedBox(height: 8),

              Text(
                _phase == _VoicePhase.command
                    ? 'Aguardando comando...'
                    : _phase == _VoicePhase.wakeWord
                        ? 'Aguardando "TABU"...'
                        : 'Toque para reativar',
                style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 2,
                  color: _active ? micColor : const Color(0xFF444444),
                ),
              ),

              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}

