import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/recitation/recitation_progress_api.dart';

RecitationAttempt practiceFixture({int number = 1, int endAyah = 1}) =>
    RecitationAttempt(
      id: '00000000-0000-4000-8000-${number.toString().padLeft(12, '0')}',
      source: endAyah == 1 ? 'manual' : 'automatic',
      surah: 1, ayah: 1, endAyah: endAyah,
      wordMatchPercent: 50, correctCount: 1, differentCount: 1,
      missingCount: 0, extraCount: 0,
      reviewWords: const [
        RecitationReviewWord(word: 'علم', missingCount: 0, differentCount: 1),
      ],
      practicedAt: DateTime.utc(2026, 12, 22, 12),
      savedAt: DateTime.utc(2026, 12, 22, 12, 1),
    );

class FakeRecitationProgressApi implements RecitationProgressApi {
  final attempts = <RecitationAttempt>[];
  final saveTokens = <String>[];
  final requestedOffsets = <int>[];
  final deletedIds = <String>[];
  String? progressToken, requestedTimezone;
  AuthException? saveError, progressError, deleteError;

  @override
  Future<RecitationAttempt> saveHistory(String token, String historyToken) async {
    progressToken = token;
    saveTokens.add(historyToken);
    if (saveError case final error?) throw error;
    final attempt = practiceFixture();
    if (!attempts.any((row) => row.id == attempt.id)) attempts.add(attempt);
    return attempt;
  }

  @override
  Future<RecitationHistoryPage> listHistory(String token,
      {int limit = 20, int offset = 0, int? surah}) async {
    progressToken = token;
    requestedOffsets.add(offset);
    final rows = attempts.where((row) => surah == null || row.surah == surah).toList();
    return RecitationHistoryPage(count: rows.length, limit: limit, offset: offset,
      attempts: rows.skip(offset).take(limit).toList());
  }

  @override
  Future<RecitationProgressSummary> getProgress(String token, {String timezone = 'UTC'}) async {
    progressToken = token;
    requestedTimezone = timezone;
    if (progressError case final error?) throw error;
    final count = attempts.length;
    return RecitationProgressSummary(
      timezone: timezone, asOf: DateTime.utc(2026, 12, 22),
      totalAttempts: count, distinctAyahs: count == 0 ? 0 : 1,
      averageWordMatch: count == 0 ? null : 50,
      bestWordMatch: count == 0 ? null : 50,
      lastPracticedAt: count == 0 ? null : attempts.first.practicedAt,
      currentStreakDays: count == 0 ? 0 : 1,
      longestStreakDays: count == 0 ? 0 : 1,
      weekly: List.generate(7, (index) => RecitationProgressDay(
        date: DateTime.utc(2026, 12, 16 + index),
        attempts: index == 6 ? count : 0,
        averageWordMatch: index == 6 && count > 0 ? 50 : null,
      )),
      reviewWords: count == 0 ? [] : attempts.first.reviewWords,
    );
  }

  @override
  Future<void> deleteHistory(String token, String attemptId) async {
    progressToken = token;
    if (deleteError case final error?) throw error;
    deletedIds.add(attemptId);
    attempts.removeWhere((attempt) => attempt.id == attemptId);
  }
}
