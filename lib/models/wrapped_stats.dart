class WrappedStats {
  final int year;
  final int liveSeconds;
  final int podcastSeconds;
  final String topPodcastName;
  final int topPodcastSeconds;
  final int topWeekday;

  WrappedStats({
    required this.year,
    required this.liveSeconds,
    required this.podcastSeconds,
    required this.topPodcastName,
    required this.topPodcastSeconds,
    required this.topWeekday,
  });

  int get liveMinutes => (liveSeconds / 60).round();
  int get podcastMinutes => (podcastSeconds / 60).round();
  int get totalMinutes => ((liveSeconds + podcastSeconds) / 60).round();
  bool get hasData => liveSeconds > 0 || podcastSeconds > 0;
  bool get hasTopPodcast => topPodcastName.isNotEmpty && topPodcastSeconds > 0;
  bool get hasWeekday => topWeekday >= 1 && topWeekday <= 7;

  factory WrappedStats.fromSessions(List<Map<String, dynamic>> sessions) {
    int live = 0;
    int podcast = 0;
    final byProgram = <String, int>{};
    final byWeekday = <int, int>{};
    for (final s in sessions) {
      final type = s['type'];
      final duration = (s['durationSeconds'] as num?)?.toInt() ?? 0;
      if (duration <= 0) continue;
      final isLive = type == 'live';
      final isPodcast = type == 'podcast';
      if (!isLive && !isPodcast) continue;
      if (isLive) {
        live += duration;
      } else {
        podcast += duration;
        final name = (s['programName'] as String?)?.trim() ?? '';
        if (name.isNotEmpty) {
          byProgram[name] = (byProgram[name] ?? 0) + duration;
        }
      }
      final date = DateTime.tryParse((s['date'] as String?) ?? '');
      if (date != null) {
        byWeekday[date.weekday] = (byWeekday[date.weekday] ?? 0) + duration;
      }
    }
    var topName = '';
    var topSeconds = 0;
    byProgram.forEach((name, seconds) {
      if (seconds > topSeconds) {
        topSeconds = seconds;
        topName = name;
      }
    });
    var topWeekday = 0;
    var topWeekdaySeconds = 0;
    byWeekday.forEach((day, seconds) {
      if (seconds > topWeekdaySeconds) {
        topWeekdaySeconds = seconds;
        topWeekday = day;
      }
    });
    return WrappedStats(
      year: DateTime.now().year,
      liveSeconds: live,
      podcastSeconds: podcast,
      topPodcastName: topName,
      topPodcastSeconds: topSeconds,
      topWeekday: topWeekday,
    );
  }
}
