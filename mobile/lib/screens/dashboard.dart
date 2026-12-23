import 'package:material_ui/material_ui.dart';

import '../auth/auth_api.dart';
import '../theme.dart';

typedef OpenModule = void Function(String title, String description);

class StudentDashboard extends StatelessWidget {
  const StudentDashboard({
    super.key,
    required this.account,
    required this.openRequests,
    this.openScholars,
    this.openAiTutor,
    this.openRecitation,
    this.openRecitationProgress,
    this.openCalendar,
    this.calendarDescription,
    required this.openWallet,
    required this.openModule,
  });

  final Account account;
  final VoidCallback openRequests;
  final VoidCallback? openScholars;
  final VoidCallback? openAiTutor;
  final VoidCallback? openRecitation;
  final VoidCallback? openRecitationProgress;
  final VoidCallback openWallet;
  final VoidCallback? openCalendar;
  final String? calendarDescription;
  final OpenModule openModule;

  @override
  Widget build(BuildContext context) {
    return ListView(
      key: const Key('student-dashboard'),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
      children: [
        _Greeting(account: account, subtitle: 'Student account'),
        const SizedBox(height: 24),
        const _SectionTitle('Find your next teacher'),
        const SizedBox(height: 12),
        _FeatureTile(
          tileKey: 'student-requests',
          icon: Icons.assignment_outlined,
          title: 'Learning requests',
          description: 'Post a request and review scholar proposals.',
          onTap: openRequests,
        ),
        const SizedBox(height: 10),
        _FeatureTile(
          tileKey: 'student-scholars',
          icon: Icons.school_outlined,
          title: 'Find scholars',
          description: 'Browse verified scholars and their ratings.',
          onTap: openScholars ?? () => openModule(
            'Find scholars',
            'Scholar search and recommendations will be connected to the existing backend.',
          ),
        ),
        const SizedBox(height: 24),
        const _SectionTitle('Quran learning'),
        const SizedBox(height: 12),
        _FeatureTile(
          tileKey: 'student-ai-tutor',
          icon: Icons.chat_bubble_outline,
          title: 'AI Quran tutor',
          description: 'Ask questions and explore Quranic knowledge.',
          onTap: openAiTutor ?? () => openModule(
            'AI Quran tutor',
            'The QuranConnect AI tutor service has not been connected to the mobile app yet.',
          ),
        ),
        const SizedBox(height: 10),
        _FeatureTile(
          tileKey: 'student-recitation',
          icon: Icons.mic_none,
          title: 'Tajweed recitation analysis',
          description: 'Practice an ayah and review recognized words.',
          onTap: openRecitation ?? () => openModule(
            'Tajweed recitation analysis',
            'Recording and recitation feedback will be available when the analysis service is connected.',
          ),
        ),
        if (openRecitationProgress != null) ...[
          const SizedBox(height: 10),
          _FeatureTile(
            tileKey: 'student-progress',
            icon: Icons.bar_chart,
            title: 'My Quran Progress',
            description: 'View saved recitations, weekly scores and practice streaks.',
            onTap: openRecitationProgress!,
          ),
        ],
        const SizedBox(height: 24),
        const _SectionTitle('Manage learning'),
        const SizedBox(height: 12),
        _FeatureTile(
          tileKey: 'student-wallet',
          icon: Icons.account_balance_wallet_outlined,
          title: 'Wallet',
          description: 'Manage tutoring payments and transactions.',
          onTap: openWallet,
        ),
        if (openCalendar != null) ...[
          const SizedBox(height: 10),
          _FeatureTile(
            tileKey: 'student-calendar',
            icon: Icons.calendar_today_outlined,
            title: 'Lesson calendar',
            description: calendarDescription ?? 'View your upcoming lessons and arrange times.',
            onTap: openCalendar!,
          ),
        ],
      ],
    );
  }
}

class ScholarDashboard extends StatelessWidget {
  const ScholarDashboard({
    super.key,
    required this.account,
    required this.openJobs,
    required this.openProposals,
    required this.openProfile,
    required this.openVerification,
    this.openCalendar,
    this.calendarDescription,
    required this.openWallet,
    this.openReviews,
    required this.openModule,
  });

  final Account account;
  final VoidCallback openJobs;
  final VoidCallback openProposals;
  final VoidCallback openProfile;
  final VoidCallback openVerification;
  final VoidCallback openWallet;
  final VoidCallback? openCalendar;
  final String? calendarDescription;
  final VoidCallback? openReviews;
  final OpenModule openModule;

  @override
  Widget build(BuildContext context) {
    return ListView(
      key: const Key('scholar-dashboard'),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
      children: [
        _Greeting(account: account, subtitle: 'Scholar account'),
        const SizedBox(height: 16),
        ScholarVerificationStatus(
          account: account,
          onProfile: openVerification,
        ),
        const SizedBox(height: 24),
        const _SectionTitle('Teaching opportunities'),
        const SizedBox(height: 12),
        _FeatureTile(
          tileKey: 'scholar-jobs',
          icon: Icons.work_outline,
          title: 'Active jobs',
          description: 'Browse open student learning requests.',
          onTap: openJobs,
        ),
        const SizedBox(height: 10),
        _FeatureTile(
          tileKey: 'scholar-proposals',
          icon: Icons.assignment_outlined,
          title: 'My proposals',
          description: 'Track applications and awarded requests.',
          onTap: openProposals,
        ),
        const SizedBox(height: 24),
        const _SectionTitle('Manage teaching'),
        const SizedBox(height: 12),
        _FeatureTile(
          tileKey: 'scholar-teaching-profile',
          icon: Icons.school_outlined,
          title: 'Teaching profile',
          description: 'Check your account and verification status.',
          onTap: openProfile,
        ),
        const SizedBox(height: 10),
        _FeatureTile(
          tileKey: 'scholar-sessions',
          icon: Icons.calendar_today_outlined,
          title: 'Teaching sessions',
          description: calendarDescription ?? 'Review your upcoming lessons.',
          onTap: openCalendar ?? () => openModule(
            'Teaching sessions',
            'The mobile app does not yet retrieve lesson schedules.',
          ),
        ),
        const SizedBox(height: 10),
        _FeatureTile(
          tileKey: 'scholar-wallet',
          icon: Icons.account_balance_wallet_outlined,
          title: 'Earnings and wallet',
          description: 'Review earnings and teaching transactions.',
          onTap: openWallet,
        ),
        if (openReviews != null) ...[
          const SizedBox(height: 10),
          _FeatureTile(
            tileKey: 'scholar-reviews',
            icon: Icons.star_outline,
            title: 'Ratings and reviews',
            description: 'Read feedback from completed lessons.',
            onTap: openReviews!,
          ),
        ],
      ],
    );
  }
}

class ScholarVerificationStatus extends StatelessWidget {
  const ScholarVerificationStatus({
    super.key,
    required this.account,
    this.onProfile,
  });

  final Account account;
  final VoidCallback? onProfile;

  String get _status {
    if (!account.requiresVerification) return 'Verified scholar';
    return switch (account.verificationStatus) {
      'pending' => 'Verification pending',
      'rejected' => 'Verification rejected',
      _ => 'Verification required',
    };
  }

  String get _description {
    if (!account.requiresVerification) {
      return 'Your scholar account is verified.';
    }
    if (account.verificationStatus == 'pending') {
      return 'Your submitted qualifications are awaiting approval.';
    }
    if (account.verificationStatus == 'rejected') {
      return 'Your qualifications need further review before you can teach.';
    }
    return 'Submit your qualifications and documents for admin review before teaching.';
  }

  @override
  Widget build(BuildContext context) {
    final verified = !account.requiresVerification;
    final color = verified ? const Color(0xFF176B55) : const Color(0xFF875900);
    return Container(
      key: const Key('scholar-verification-status'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: verified ? const Color(0xFFE8F6EE) : const Color(0xFFFFF5DE),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                verified ? Icons.check_circle_outline : Icons.info_outline,
                color: color,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _status,
                  style: TextStyle(
                    color: color,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(_description, style: TextStyle(color: color, height: 1.4)),
          if (onProfile != null) ...[
            const SizedBox(height: 8),
            TextButton(
              key: const Key('open-verification'),
              onPressed: onProfile,
              child: const Text('View verification'),
            ),
          ],
        ],
      ),
    );
  }
}

class _Greeting extends StatelessWidget {
  const _Greeting({required this.account, required this.subtitle});

  final Account account;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final name = account.firstName.trim().isEmpty
        ? account.username
        : account.firstName.trim();
    return Container(
      decoration: BoxDecoration(
        color: quranBlue,
        borderRadius: BorderRadius.circular(22),
      ),
      padding: const EdgeInsets.all(22),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Assalamu alaikum,',
                  style: TextStyle(color: Color(0xFFD7F2F8), fontSize: 16),
                ),
                const SizedBox(height: 4),
                Text(
                  name,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 12),
                Text(subtitle, style: const TextStyle(color: Colors.white)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF258EA8),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Icon(
              account.role == 'tutor'
                  ? Icons.menu_book_outlined
                  : Icons.school_outlined,
              color: Colors.white,
              size: 38,
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Text(
    title,
    style: const TextStyle(
      fontSize: 19,
      fontWeight: FontWeight.w700,
      color: quranInk,
    ),
  );
}

class _FeatureTile extends StatelessWidget {
  const _FeatureTile({
    required this.tileKey,
    required this.icon,
    required this.title,
    required this.description,
    required this.onTap,
  });

  final String tileKey;
  final IconData icon;
  final String title;
  final String description;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFDCE6E9)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key(tileKey),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: quranTint,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: quranBlue, size: 26),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(
                      color: quranInk, fontSize: 16, fontWeight: FontWeight.w700,
                    )),
                    const SizedBox(height: 3),
                    Text(description, style: const TextStyle(
                      color: quranMuted, fontSize: 13, height: 1.35,
                    )),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              const Icon(Icons.chevron_right, color: quranMuted),
            ],
          ),
        ),
      ),
    );
  }
}

/// Explicit placeholder for modules whose mobile APIs have not been connected.
class ModulePendingView extends StatelessWidget {
  const ModulePendingView({
    super.key,
    required this.icon,
    required this.description,
  });

  final IconData icon;
  final String description;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(28),
      children: [
        const SizedBox(height: 36),
        Container(
          alignment: Alignment.center,
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: quranTint,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Icon(icon, color: quranBlue, size: 46),
          ),
        ),
        const SizedBox(height: 24),
        const Text(
          'Not connected yet',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 23, fontWeight: FontWeight.w700, color: quranInk),
        ),
        const SizedBox(height: 10),
        Text(
          description,
          textAlign: TextAlign.center,
          style: const TextStyle(color: quranMuted, fontSize: 15, height: 1.5),
        ),
      ],
    );
  }
}

