import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cuacfm/data/datasource/wrapped_local_datasource_contract.dart';
import 'package:cuacfm/domain/repository/radiocom_repository_contract.dart';
import 'package:cuacfm/domain/result/result.dart';
import 'package:cuacfm/models/program.dart';
import 'package:cuacfm/models/wrapped_stats.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:injector/injector.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';

class WrappedView extends StatefulWidget {
  const WrappedView({Key? key}) : super(key: key);

  static final DateTime launchDay = DateTime(2026, 12, 13, 0, 1);
  static final DateTime hideDay = DateTime(2027, 1, 2, 0, 1);

  static bool isAvailable() {
    final now = DateTime.now();
    return !now.isBefore(launchDay) && now.isBefore(hideDay);
  }

  @override
  State<WrappedView> createState() => _WrappedViewState();
}

class _WrappedViewState extends State<WrappedView>
    with TickerProviderStateMixin {
  static const _yellow = Color(0xFFFFD400);
  static const _loopSeconds = 20.0;

  final PageController _controller = PageController();
  final GlobalKey _shotKey = GlobalKey();
  late final AnimationController _timeCtrl;
  late final AnimationController _decorCtrl;
  ui.FragmentShader? _shader;

  late final WrappedStats _stats;
  int _index = 0;
  bool _topRevealed = false;
  String? _topLogoUrl;
  String _userName = '';
  List<String> _programNames = [];

  @override
  void initState() {
    super.initState();
    _timeCtrl = AnimationController(
        vsync: this, duration: const Duration(seconds: 20))
      ..repeat();
    _decorCtrl = AnimationController(
        vsync: this, duration: const Duration(seconds: 5))
      ..repeat();
    _loadShader();
    List<Map<String, dynamic>> sessions = [];
    try {
      sessions = Injector.appInstance
          .get<WrappedLocalDataSourceContract>()
          .getSessions();
    } catch (_) {}
    final filtered = sessions.where((s) {
      final d = DateTime.tryParse((s['date'] as String?) ?? '');
      return d == null || !d.isAfter(WrappedView.launchDay);
    }).toList();
    _stats = WrappedStats.fromSessions(filtered);
    _loadName();
    if (_stats.hasTopPodcast) _resolveTopLogo();
  }

  Future<void> _loadName() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final name = prefs.getString('user_name') ?? '';
      if (mounted && name.isNotEmpty) setState(() => _userName = name);
    } catch (_) {}
  }

  Future<void> _loadShader() async {
    try {
      final program =
          await ui.FragmentProgram.fromAsset('shaders/cuac_wrapped_bg.frag');
      if (mounted) setState(() => _shader = program.fragmentShader());
    } catch (_) {}
  }

  Future<void> _resolveTopLogo() async {
    try {
      final result = await Injector.appInstance
          .get<CuacRepositoryContract>()
          .getAllPodcasts();
      if (result is! Success) return;
      final programs = List<Program>.from(result.data ?? []);
      final names = programs
          .map((p) => p.name.trim())
          .where((n) => n.isNotEmpty)
          .toList();
      final target = _stats.topPodcastName.toLowerCase().trim();
      String? logo;
      for (final p in programs) {
        if (p.name.toLowerCase().trim() == target && p.logoUrl.isNotEmpty) {
          logo = p.logoUrl;
          break;
        }
      }
      if (mounted) {
        setState(() {
          _programNames = names;
          if (logo != null) _topLogoUrl = logo;
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _timeCtrl.dispose();
    _decorCtrl.dispose();
    _controller.dispose();
    super.dispose();
  }

  List<Widget> get _pages => [
        _introPage(),
        _statPage(
          value: _stats.totalMinutes,
          unit: 'minutos',
          title: 'en total',
          active: _index == 1,
        ),
        _statPage(
          value: _stats.liveMinutes,
          unit: 'minutos',
          title: 'de radio en directo',
          active: _index == 2,
        ),
        _statPage(
          value: _stats.podcastMinutes,
          unit: 'minutos',
          title: 'de podcasts',
          active: _index == 3,
        ),
        _weekdayPage(_index == 4),
        _topPodcastPage(_index == 5),
        _thanksPage(_index == 6),
      ];

  bool get _isStatPage => _index >= 1 && _index <= 5;

  void _next() {
    if (_index < _pages.length - 1) {
      _controller.nextPage(
          duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
    } else {
      Navigator.of(context).maybePop();
    }
  }

  void _prev() {
    if (_index > 0) {
      _controller.previousPage(
          duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
    }
  }

  Future<void> _share() async {
    try {
      final boundary =
          _shotKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return;
      final image = await boundary.toImage(pixelRatio: 3.0);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) return;
      final dir = await getTemporaryDirectory();
      final file = File(
          '${dir.path}/cuac_wrapped_${DateTime.now().millisecondsSinceEpoch}.png');
      await file.writeAsBytes(bytes.buffer.asUint8List());
      await SharePlus.instance.share(ShareParams(
        files: [XFile(file.path)],
        text: 'O meu CUAC Wrapped ${_stats.year} 📻 #CUACFM',
      ));
    } catch (_) {}
  }

  Future<void> _shareApp() async {
    try {
      await SharePlus.instance.share(ShareParams(
        text:
            'Escoita CUAC FM, a radio comunitaria da Coruña, na súa app: https://play.google.com/store/apps/details?id=com.app.cuacfm.radio.coruna',
      ));
    } catch (_) {}
  }

  Future<void> _rateApp() async {
    try {
      final review = InAppReview.instance;
      if (await review.isAvailable()) {
        await review.requestReview();
      } else {
        await review.openStoreListing();
      }
    } catch (_) {}
  }

  String _format(int n) {
    final s = n.toString();
    final buffer = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buffer.write('.');
      buffer.write(s[i]);
    }
    return buffer.toString();
  }

  @override
  Widget build(BuildContext context) {
    final pages = _pages;
    return Material(
      color: const Color(0xFF07060B),
      child: Stack(
        children: [
          RepaintBoundary(
            key: _shotKey,
            child: Stack(
              children: [
                Positioned.fill(
                  child: _shader == null
                      ? const ColoredBox(color: Color(0xFF07060B))
                      : AnimatedBuilder(
                          animation: _timeCtrl,
                          builder: (_, __) => CustomPaint(
                            size: Size.infinite,
                            painter: _ShaderPainter(
                                _shader!, _timeCtrl.value * _loopSeconds),
                          ),
                        ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child:
                        Container(color: Colors.black.withValues(alpha: 0.28)),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(child: _decorLayer()),
                ),
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTapUp: (details) {
                      final w = MediaQuery.of(context).size.width;
                      if (details.globalPosition.dx < w * 0.33) {
                        _prev();
                      } else {
                        _next();
                      }
                    },
                    child: PageView(
                      controller: _controller,
                      onPageChanged: (i) => setState(() {
                        _index = i;
                        _topRevealed = false;
                      }),
                      children: pages,
                    ),
                  ),
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 64),
                        child: Center(
                          child: Text('CUAC FM · Wrapped ${_stats.year}',
                              style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.75),
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1)),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: IgnorePointer(
                          child: Row(
                            children: List.generate(pages.length, (i) {
                              final done = i <= _index;
                              return Expanded(
                                child: Container(
                                  height: 3,
                                  margin:
                                      const EdgeInsets.symmetric(horizontal: 3),
                                  decoration: BoxDecoration(
                                    color: done
                                        ? Colors.white
                                        : Colors.white.withValues(alpha: 0.3),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              );
                            }),
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white),
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                if (_isStatPage) _shareButton(_share),
                const SizedBox(height: 28),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static const _decNote1 = 'assets/graphics/wrapped/note1.png';
  static const _decNote2 = 'assets/graphics/wrapped/note2.png';
  static const _decRibbon1 = 'assets/graphics/wrapped/ribbon1.png';
  static const _decRibbon2 = 'assets/graphics/wrapped/ribbon2.png';
  static const _decRibbon3 = 'assets/graphics/wrapped/ribbon3.png';
  static const _decRibbon4 = 'assets/graphics/wrapped/ribbon4.png';
  static const _decRibbon5 = 'assets/graphics/wrapped/ribbon5.png';
  static const _decDuck = 'assets/graphics/wrapped/duck.png';
  static const _decMic = 'assets/graphics/wrapped/mic.png';
  static const _decHeadphones = 'assets/graphics/wrapped/headphones.png';
  static const _decHeart = 'assets/graphics/wrapped/heart_holo.png';

  Widget _decorLayer() {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 520),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, anim) {
        final pop = CurvedAnimation(parent: anim, curve: Curves.easeOutBack);
        return FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.6, end: 1.0).animate(pop),
            child: child,
          ),
        );
      },
      child: (_index >= 0 && _index <= 5)
          ? KeyedSubtree(
              key: ValueKey('decor_$_index'),
              child: Stack(children: _decorItems(_index)))
          : const SizedBox.shrink(key: ValueKey('decor_none')),
    );
  }

  Widget _thanksHeart(bool active) {
    return TweenAnimationBuilder<double>(
      key: ValueKey('thanks_heart_$active'),
      tween: Tween(begin: 0.0, end: active ? 1.0 : 0.0),
      duration: const Duration(milliseconds: 900),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, (1.0 - t) * 46),
          child: child,
        ),
      ),
      child: AnimatedBuilder(
        animation: _decorCtrl,
        builder: (context, child) {
          final t = _decorCtrl.value * 2 * math.pi;
          return Transform.translate(
            offset: Offset(0, math.sin(t) * 5),
            child: child,
          );
        },
        child: _decorImage(_decHeart, 108),
      ),
    );
  }

  List<Widget> _decorItems(int index) {
    switch (index) {
      case 0:
        return [
          _decor(top: 70, left: 12, size: 70, asset: _decRibbon1, phase: 0.0),
          _decor(top: 84, right: 12, size: 80, asset: _decRibbon2, phase: 1.4),
          _decor(top: 190, right: 16, size: 44, asset: _decRibbon3, phase: 2.6),
          _decor(bottom: 118, left: 14, size: 76, asset: _decRibbon4, phase: 1.9),
          _decor(bottom: 126, right: 14, size: 60, asset: _decRibbon5, phase: 3.0),
        ];
      case 1:
        return [
          _decor(top: 88, left: 14, size: 72, asset: _decRibbon1, phase: 0.0),
          _decor(top: 92, right: 14, size: 66, asset: _decNote1, phase: 1.0),
          _decor(top: 270, right: 10, size: 46, asset: _decNote2, phase: 2.2),
          _decor(bottom: 112, left: 16, size: 74, asset: _decDuck, phase: 1.8),
          _decor(bottom: 118, right: 16, size: 64, asset: _decRibbon4, phase: 3.0),
        ];
      case 2:
        return [
          _decor(top: 88, left: 14, size: 62, asset: _decMic, phase: 0.6),
          _decor(top: 92, right: 14, size: 70, asset: _decRibbon2, phase: 2.4),
          _decor(top: 255, left: 10, size: 46, asset: _decNote1, phase: 1.3),
          _decor(bottom: 112, left: 16, size: 80, asset: _decNote2, phase: 1.2),
          _decor(bottom: 118, right: 16, size: 66, asset: _decRibbon5, phase: 3.1),
        ];
      case 3:
        return [
          _decor(top: 88, left: 14, size: 58, asset: _decRibbon3, phase: 1.1),
          _decor(top: 92, right: 14, size: 92, asset: _decHeadphones, phase: 3.0),
          _decor(top: 270, right: 10, size: 50, asset: _decDuck, phase: 0.4),
          _decor(bottom: 210, left: 12, size: 46, asset: _decNote1, phase: 2.0),
          _decor(bottom: 112, right: 16, size: 68, asset: _decRibbon1, phase: 1.6),
        ];
      case 4:
        return [
          _decor(top: 88, left: 14, size: 72, asset: _decDuck, phase: 0.3),
          _decor(top: 92, right: 14, size: 64, asset: _decRibbon4, phase: 2.0),
          _decor(top: 255, left: 10, size: 48, asset: _decMic, phase: 1.5),
          _decor(bottom: 112, left: 16, size: 72, asset: _decNote2, phase: 1.1),
          _decor(bottom: 205, right: 12, size: 58, asset: _decRibbon2, phase: 2.7),
        ];
      case 5:
        return [
          _decor(top: 84, left: 14, size: 54, asset: _decRibbon3, phase: 2.6),
          _decor(top: 90, right: 14, size: 60, asset: _decDuck, phase: 0.9),
          _decor(top: 268, right: 12, size: 44, asset: _decNote2, phase: 1.7),
          _decor(bottom: 112, left: 16, size: 66, asset: _decDuck, phase: 0.2),
          _decor(bottom: 118, right: 16, size: 54, asset: _decRibbon5, phase: 2.3),
        ];
      default:
        return const [];
    }
  }

  Widget _decor({
    required double size,
    required String asset,
    required double phase,
    double? top,
    double? left,
    double? right,
    double? bottom,
  }) {
    return Positioned(
      top: top,
      left: left,
      right: right,
      bottom: bottom,
      child: AnimatedBuilder(
        animation: _decorCtrl,
        builder: (context, child) {
          final t = _decorCtrl.value * 2 * math.pi + phase;
          return Transform.translate(
            offset: Offset(math.sin(t) * 5, math.cos(t) * 7),
            child: Transform.rotate(angle: math.sin(t) * 0.07, child: child),
          );
        },
        child: _decorImage(asset, size),
      ),
    );
  }

  Widget _decorImage(String asset, double size) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Transform.translate(
          offset: const Offset(0, 5),
          child: ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6),
            child: Image.asset(asset,
                width: size,
                color: Colors.black.withValues(alpha: 0.32),
                colorBlendMode: BlendMode.srcIn),
          ),
        ),
        Image.asset(asset, width: size),
      ],
    );
  }

  Widget _introPage() {
    return Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _entrance(
            850,
            Text(
                _userName.isEmpty
                    ? 'Aquí está o teu ${_stats.year} na radio comunitaria'
                    : '$_userName, aquí está o teu ${_stats.year} na radio comunitaria',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 38,
                    height: 1.15,
                    fontWeight: FontWeight.w800,
                    shadows: [Shadow(color: Colors.black54, blurRadius: 12)])),
          ),
          const SizedBox(height: 20),
          _entrance(
            1200,
            const Text('Un repaso ao que escoitaches este ano en CUAC FM.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white70, fontSize: 16)),
          ),
          const SizedBox(height: 28),
          _entrance(1550, _pill('Toca para comezar  →', dark: true)),
        ],
      ),
    );
  }

  Widget _entrance(int ms, Widget child) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: Duration(milliseconds: ms),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, t, c) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, (1.0 - t) * 90),
          child: Transform.scale(scale: 0.9 + 0.1 * t, child: c),
        ),
      ),
    );
  }

  Widget _statPage({
    required int value,
    required String unit,
    required String title,
    required bool active,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text('Escoitaches',
                style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.9),
                    fontSize: 22,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            _counter(value, active),
            const SizedBox(height: 6),
            Text('$unit $title',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    shadows: [Shadow(color: Colors.black54, blurRadius: 10)])),
          ],
        ),
      ),
    );
  }

  Widget _counter(int value, bool active) {
    return TweenAnimationBuilder<double>(
      key: ValueKey('counter_${value}_$active'),
      tween: Tween(begin: 0.0, end: active ? value.toDouble() : 0.0),
      duration: const Duration(milliseconds: 1500),
      curve: Curves.easeOutCubic,
      builder: (context, v, child) {
        final shown = _format(v.round());
        final progress = value == 0 ? 1.0 : (v / value).clamp(0.0, 1.0);
        final stretch = 1.0 + (1.0 - progress) * 3.6;
        final squeeze = 1.0 - (1.0 - progress) * 0.35;
        final dx = (1.0 - progress) * 18.0;
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.diagonal3Values(squeeze, stretch, 1.0),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Transform.translate(
                  offset: Offset(dx, 0),
                  child: Text(shown,
                      textAlign: TextAlign.center,
                      style: _numStyle(const Color(0xFFFF3B30), false))),
              Transform.translate(
                  offset: Offset(-dx, 0),
                  child: Text(shown,
                      textAlign: TextAlign.center,
                      style: _numStyle(const Color(0xFF2D7DFF), false))),
              Text(shown,
                  textAlign: TextAlign.center,
                  style: _numStyle(Colors.white, true)),
            ],
          ),
        );
      },
    );
  }

  TextStyle _numStyle(Color c, bool shadow) {
    return TextStyle(
      color: c,
      fontSize: 88,
      height: 1.0,
      fontWeight: FontWeight.w900,
      shadows: shadow
          ? const [Shadow(color: Colors.black54, blurRadius: 16)]
          : null,
    );
  }

  Widget _topPodcastPage(bool active) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: AnimatedSize(
          duration: const Duration(milliseconds: 600),
          curve: Curves.easeInOut,
          alignment: Alignment.topCenter,
          child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text('O teu podcast favorito',
                style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.9),
                    fontSize: 22,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 14),
            if (_stats.hasTopPodcast)
              _RouletteText(
                key: ValueKey('top_$active'),
                finalText: _stats.topPodcastName,
                candidates: _programNames,
                active: active,
                style: _bigTitleStyle,
                boxHeight: 148,
                maxLines: 3,
                onSettled: () {
                  Future.delayed(const Duration(milliseconds: 420), () {
                    if (mounted && _index == 5) {
                      setState(() => _topRevealed = true);
                    }
                  });
                },
              )
            else
              const Text('Aínda sen datos',
                  textAlign: TextAlign.center, style: _bigTitleStyle),
            if (_stats.hasTopPodcast && _topRevealed)
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0.0, end: 1.0),
                duration: const Duration(milliseconds: 950),
                curve: const Interval(0.6, 1.0, curve: Curves.easeOutCubic),
                builder: (context, o, child) => Opacity(
                    opacity: o.clamp(0.0, 1.0),
                    child:
                        Transform.scale(scale: 0.92 + 0.08 * o, child: child)),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_topLogoUrl != null) ...[
                      const SizedBox(height: 22),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: Image.network(
                          _topLogoUrl!,
                          width: 150,
                          height: 150,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) =>
                              const SizedBox.shrink(),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    _minutesCounter(
                        (_stats.topPodcastSeconds / 60).round(), true),
                  ],
                ),
              ),
          ],
        ),
        ),
      ),
    );
  }

  Widget _minutesCounter(int value, bool active) {
    return TweenAnimationBuilder<double>(
      key: ValueKey('mins_${value}_$active'),
      tween: Tween(begin: 0.0, end: active ? value.toDouble() : 0.0),
      duration: const Duration(milliseconds: 1400),
      curve: Curves.easeOutCubic,
      builder: (context, v, child) => Text(
          '${_format(v.round())} minutos escoitados',
          textAlign: TextAlign.center,
          style: const TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.w600,
              shadows: [Shadow(color: Colors.black54, blurRadius: 10)])),
    );
  }

  Widget _weekdayPage(bool active) {
    const names = [
      '',
      'Os luns',
      'Os martes',
      'Os mércores',
      'Os xoves',
      'Os venres',
      'Os sábados',
      'Os domingos'
    ];
    final name = _stats.hasWeekday ? names[_stats.topWeekday] : 'Aínda sen datos';
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text('O teu día na radio',
                style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.9),
                    fontSize: 22,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 14),
            _stats.hasWeekday
                ? _RouletteText(
                    key: ValueKey('day_$active'),
                    finalText: name,
                    candidates: const [
                      'Os luns',
                      'Os martes',
                      'Os mércores',
                      'Os xoves',
                      'Os venres',
                      'Os sábados',
                      'Os domingos'
                    ],
                    active: active,
                    style: _bigDayStyle,
                    boxHeight: 70,
                    maxLines: 1,
                    scaleDown: true,
                  )
                : const Text('Aínda sen datos',
                    textAlign: TextAlign.center, style: _bigDayStyle),
            if (_stats.hasWeekday) ...[
              const SizedBox(height: 14),
              const Text('é cando máis escoitas CUAC FM',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                      shadows: [Shadow(color: Colors.black54, blurRadius: 10)])),
            ],
          ],
        ),
      ),
    );
  }

  static const _bigTitleStyle = TextStyle(
      color: Colors.white,
      fontSize: 40,
      height: 1.1,
      fontWeight: FontWeight.w900,
      shadows: [Shadow(color: Colors.black54, blurRadius: 14)]);

  static const _bigDayStyle = TextStyle(
      color: Colors.white,
      fontSize: 56,
      height: 1.0,
      fontWeight: FontWeight.w900,
      shadows: [Shadow(color: Colors.black54, blurRadius: 14)]);

  Widget _thanksPage(bool active) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _thanksHeart(active),
            const SizedBox(height: 16),
            Text(_userName.isEmpty ? 'Grazas!' : 'Grazas, $_userName!',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 38,
                    height: 1.0,
                    fontWeight: FontWeight.w900,
                    shadows: [Shadow(color: Colors.black54, blurRadius: 14)])),
            const SizedBox(height: 14),
            const Text('Escoitando CUAC\ne usando a nosa app\ntamén nos apoias.',
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                    shadows: [Shadow(color: Colors.black54, blurRadius: 10)])),
            const SizedBox(height: 30),
            _actionPill(Icons.ios_share, 'Compartir app', _shareApp,
                dark: true),
            const SizedBox(height: 12),
            _actionPill(Icons.star_rate_rounded, 'Valorar a app', _rateApp,
                dark: true),
            const SizedBox(height: 26),
            Text(
                'Todos os datos deste wrapped calcúlanse e gárdanse neste dispositivo. Non se envía ningún dato aos servidores de CUAC.',
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.55),
                    fontSize: 12,
                    height: 1.4,
                    fontWeight: FontWeight.w400)),
          ],
        ),
      ),
    );
  }

  Widget _actionPill(IconData icon, String text, VoidCallback onTap,
      {bool dark = false}) {
    final fg = dark ? Colors.white : const Color(0xFF17132E);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
        decoration: BoxDecoration(
          color: dark ? const Color(0xFF0E0B01) : _yellow,
          borderRadius: BorderRadius.circular(30),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: fg, size: 19),
            const SizedBox(width: 8),
            Text(text,
                style: TextStyle(
                    color: fg, fontSize: 15, fontWeight: FontWeight.w800)),
          ],
        ),
      ),
    );
  }

  Widget _shareButton(VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 14),
        decoration: BoxDecoration(
          color: const Color(0xFF0E0B01),
          borderRadius: BorderRadius.circular(30),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.ios_share, color: Colors.white, size: 20),
            SizedBox(width: 8),
            Text('Compartir',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w800)),
          ],
        ),
      ),
    );
  }

  Widget _pill(String text, {bool dark = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF0E0B01) : _yellow,
        borderRadius: BorderRadius.circular(30),
      ),
      child: Text(text,
          style: TextStyle(
              color: dark ? Colors.white : const Color(0xFF17132E),
              fontSize: 16,
              fontWeight: FontWeight.w800)),
    );
  }
}

class _ShaderPainter extends CustomPainter {
  final ui.FragmentShader shader;
  final double time;
  _ShaderPainter(this.shader, this.time);

  @override
  void paint(Canvas canvas, Size size) {
    shader.setFloat(0, size.width);
    shader.setFloat(1, size.height);
    shader.setFloat(2, time);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(covariant _ShaderPainter oldDelegate) =>
      oldDelegate.time != time;
}

class _RouletteText extends StatefulWidget {
  final String finalText;
  final List<String> candidates;
  final bool active;
  final TextStyle style;
  final double boxHeight;
  final int maxLines;
  final bool scaleDown;
  final VoidCallback? onSettled;
  const _RouletteText({
    Key? key,
    required this.finalText,
    required this.candidates,
    required this.active,
    required this.style,
    required this.boxHeight,
    this.maxLines = 3,
    this.scaleDown = false,
    this.onSettled,
  }) : super(key: key);

  @override
  State<_RouletteText> createState() => _RouletteTextState();
}

class _RouletteTextState extends State<_RouletteText> {
  late String _text;
  Timer? _timer;
  final math.Random _rnd = math.Random();

  @override
  void initState() {
    super.initState();
    _text = widget.active ? '' : widget.finalText;
    if (widget.active) _start();
  }

  void _start() {
    if (widget.candidates.isEmpty) {
      setState(() => _text = widget.finalText);
      widget.onSettled?.call();
      return;
    }
    var ticks = 0;
    const total = 15;
    _timer = Timer.periodic(const Duration(milliseconds: 85), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      ticks++;
      if (ticks >= total) {
        t.cancel();
        setState(() => _text = widget.finalText);
        widget.onSettled?.call();
      } else {
        setState(() =>
            _text = widget.candidates[_rnd.nextInt(widget.candidates.length)]);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Text(
      _text,
      textAlign: TextAlign.center,
      maxLines: widget.maxLines,
      overflow: TextOverflow.ellipsis,
      style: widget.style,
    );
    return SizedBox(
      height: widget.boxHeight,
      width: double.infinity,
      child: Center(
        child: widget.scaleDown
            ? FittedBox(fit: BoxFit.scaleDown, child: text)
            : text,
      ),
    );
  }
}
