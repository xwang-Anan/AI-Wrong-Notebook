import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_settings_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_question_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_ai_conversation_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_analysis_job_repository.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    show AppDatabase;
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/domain/services/question_classification_service.dart';
import 'package:smart_wrong_notebook/src/data/services/app_analysis_job_runner.dart';
import 'package:smart_wrong_notebook/src/data/services/seed_importer.dart';
import 'package:smart_wrong_notebook/src/data/services/material_service.dart';
import 'package:smart_wrong_notebook/src/data/services/legacy_classification_migrator.dart';
import 'package:smart_wrong_notebook/src/data/services/ai_learning_task_coordinator.dart';
import 'package:smart_wrong_notebook/src/data/services/question_analysis_coordinator.dart';
import 'package:smart_wrong_notebook/src/domain/services/analysis_job_queue_executor.dart';
import 'package:smart_wrong_notebook/src/app/theme/app_theme.dart';
import 'package:smart_wrong_notebook/src/app/theme/design_tokens.dart';
import 'package:smart_wrong_notebook/src/app/layout/app_layout.dart';
import 'package:smart_wrong_notebook/src/app/theme/display_settings.dart';
import 'package:smart_wrong_notebook/src/app/theme/eink_theme.dart';
import 'package:smart_wrong_notebook/src/domain/models/student_profile.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/services/school_calendar.dart';
import 'package:smart_wrong_notebook/src/features/home/presentation/home_screen.dart';
import 'package:smart_wrong_notebook/src/features/notebook/presentation/inbox_screen.dart';
import 'package:smart_wrong_notebook/src/features/notebook/presentation/notebook_screen.dart';
import 'package:smart_wrong_notebook/src/features/notebook/presentation/question_detail_screen.dart';
import 'package:smart_wrong_notebook/src/features/review/presentation/review_screen.dart';
import 'package:smart_wrong_notebook/src/features/onboarding/presentation/onboarding_screen.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/settings_screen.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/provider_config_screen.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/subject_management_screen.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/prompt_settings_screen.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/data_management_screen.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/display_settings_screen.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/student_profile_screen.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/about_screen.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/seed_audit_screen.dart';
import 'package:smart_wrong_notebook/src/features/capture/presentation/question_correction_screen.dart';
import 'package:smart_wrong_notebook/src/features/capture/presentation/image_crop_screen.dart';
import 'package:smart_wrong_notebook/src/features/materials/presentation/material_capture_screen.dart';
import 'package:smart_wrong_notebook/src/features/ocr/presentation/question_save_confirmation_screen.dart';
import 'package:smart_wrong_notebook/src/features/ocr/presentation/question_split_confirmation_screen.dart';
import 'package:smart_wrong_notebook/src/features/analysis/presentation/analysis_loading_screen.dart';
import 'package:smart_wrong_notebook/src/features/analysis/presentation/analysis_result_screen.dart';
import 'package:smart_wrong_notebook/src/features/analysis/presentation/question_text_correction_screen.dart';
import 'package:smart_wrong_notebook/src/features/analysis/presentation/exercise_practice_screen.dart';
import 'package:smart_wrong_notebook/src/features/analysis/presentation/subject_analysis_screen.dart';
import 'package:smart_wrong_notebook/src/features/review/presentation/review_history_screen.dart';
import 'package:smart_wrong_notebook/src/features/papers/presentation/paper_list_screen.dart';
import 'package:smart_wrong_notebook/src/data/files/image_storage_service.dart';
import 'package:smart_wrong_notebook/src/shared/widgets/katex_math_view.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  KatexMathView.preload();

  final db = AppDatabase();
  // 首次启动导入 CN 知识点体系种子；失败不阻塞应用（大纲/教材库入口会提示重试）。
  try {
    await SeedImporter(db).ensureImported();
    await LegacyClassificationMigrator(db).migrate();
  } catch (_) {}
  final settingsRepo = DriftSettingsRepository(db);
  final questionRepo = DriftQuestionRepository(
    db,
    profileLoader: () async => StudentProfile.parse(
      await settingsRepo.getString(StudentProfile.settingsKey),
    ),
  );
  final aiConversationRepo = DriftAiConversationRepository(db);
  final aiService = AiAnalysisService(
    settingsRepository: settingsRepo,
    materialContextLoader: (materialId) =>
        MaterialService(db).contextText(materialId),
  );
  final classificationService = QuestionClassificationService(
    db: db,
    taxonomy: TaxonomyRepository(db),
    settingsRepository: settingsRepo,
  );
  final analysisJobRepo = DriftAnalysisJobRepository(db);
  final analysisJobExecutor = AnalysisJobQueueExecutor(
    repository: analysisJobRepo,
    runner: AppAnalysisJobRunner(
      aiService,
      questionRepository: questionRepo,
      analysisJobRepository: analysisJobRepo,
    ),
  );
  final questionAnalysisCoordinator = QueuedQuestionAnalysisCoordinator(
    service: aiService,
    settingsRepository: settingsRepo,
    repository: analysisJobRepo,
    executor: analysisJobExecutor,
  );
  final aiLearningTaskCoordinator = QueuedAiLearningTaskCoordinator(
    settingsRepository: settingsRepo,
    repository: analysisJobRepo,
    executor: analysisJobExecutor,
    questionRepository: questionRepo,
  );

  final navigatorKey = GlobalKey<NavigatorState>();
  final router = GoRouter(
    navigatorKey: navigatorKey,
    initialLocation: '/',
    routes: [
      GoRoute(
          path: '/onboarding',
          builder: (context, state) => const OnboardingScreen()),
      StatefulShellRoute.indexedStack(
        builder: (BuildContext context, GoRouterState state,
            StatefulNavigationShell navigationShell) {
          return ScaffoldWithNavBar(navigationShell: navigationShell);
        },
        branches: <StatefulShellBranch>[
          StatefulShellBranch(routes: [
            GoRoute(path: '/', builder: (_, __) => const HomeScreen())
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
                path: '/notebook', builder: (_, __) => const NotebookScreen())
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/review', builder: (_, __) => const ReviewScreen())
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/settings',
              builder: (_, __) => const SettingsScreen(),
              routes: [
                GoRoute(
                    path: 'provider',
                    builder: (_, __) => const ProviderConfigScreen()),
                GoRoute(
                    path: 'subjects',
                    builder: (_, __) => const SubjectManagementScreen()),
                GoRoute(
                    path: 'prompts',
                    builder: (_, __) => const PromptSettingsScreen()),
                GoRoute(
                    path: 'data',
                    builder: (_, __) => const DataManagementScreen()),
                GoRoute(
                    path: 'display',
                    builder: (_, __) => const DisplaySettingsScreen()),
                GoRoute(
                    path: 'profile',
                    builder: (_, __) => const StudentProfileScreen()),
                GoRoute(
                    path: 'about',
                    builder: (_, __) => const AboutScreen()),
                GoRoute(
                    path: 'seed-audit',
                    builder: (_, __) => const SeedAuditScreen()),
                GoRoute(
                    path: 'inbox',
                    builder: (_, __) => const InboxScreen()),
              ],
            ),
          ]),
        ],
      ),
      GoRoute(
          path: '/capture/crop',
          builder: (context, state) => const ImageCropScreen()),
      GoRoute(
          path: '/capture/material',
          builder: (context, state) => MaterialCaptureScreen(
                materialId: state.uri.queryParameters['id'],
              )),
      GoRoute(
          path: '/capture/correction',
          builder: (context, state) => const QuestionCorrectionScreen()),
      GoRoute(
          path: '/capture/save-confirmation',
          builder: (context, state) => const QuestionSaveConfirmationScreen()),
      GoRoute(
          path: '/capture/split-confirmation',
          builder: (context, state) => const QuestionSplitConfirmationScreen()),
      GoRoute(
          path: '/analysis/loading',
          builder: (context, state) => const AnalysisLoadingScreen()),
      GoRoute(
          path: '/analysis/result',
          builder: (context, state) => const AnalysisResultScreen()),
      GoRoute(
        path: '/analysis/text-correction',
        builder: (context, state) => const QuestionTextCorrectionScreen(),
      ),
      GoRoute(
        path: '/analysis/subject',
        builder: (context, state) => const SubjectAnalysisScreen(),
      ),
      GoRoute(
          path: '/exercise/practice',
          builder: (context, state) => const ExercisePracticeScreen()),
      GoRoute(
          path: '/notebook/question/:id',
          builder: (context, state) => const QuestionDetailScreen()),
      GoRoute(
          path: '/review/history',
          builder: (context, state) => const ReviewHistoryScreen()),
      GoRoute(
          path: '/papers',
          builder: (context, state) => const PaperListScreen()),
    ],
  );

  // Defer onboarding check to avoid blocking startup
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    try {
      final onboardingDone = await settingsRepo.getString('onboarding_done');
      if (onboardingDone == null) {
        router.go('/onboarding');
        return;
      }
      // 每年 9 月首次打开时弹一次新学年确认；确认后本学年不再重复弹。
      final profile = StudentProfile.parse(
        await settingsRepo.getString(StudentProfile.settingsKey),
      );
      final now = DateTime.now();
      if (profile.isConfigured &&
          SchoolCalendar.shouldPromptSchoolYear(
              now, profile.lastSchoolYearPrompted)) {
        final context = navigatorKey.currentContext;
        if (context != null) {
          final term = SchoolCalendar.resolve(now, profile.enrollmentYear);
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: const Text('新学年确认'),
              content: Text(
                '已升入 ${term.stage.label}${term.gradeLabel}（${term.schoolYear} ${term.semester}）。\n\n'
                '教材版本是否有变化？如需修改，可在「设置 → 学生档案」中调整。\n'
                '确认后，新录入的题目将自动记录当前学段与年级。',
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('稍后再说'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const Text('确认'),
                ),
              ],
            ),
          );
          if (confirmed == true) {
            await settingsRepo.setString(
              StudentProfile.settingsKey,
              profile.copyWith(lastSchoolYearPrompted: now.year).encode(),
            );
          }
        }
      }
    } catch (_) {}
  });

  runApp(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        settingsRepositoryProvider.overrideWithValue(settingsRepo),
        questionRepositoryProvider.overrideWithValue(questionRepo),
        aiConversationRepositoryProvider.overrideWithValue(aiConversationRepo),
        analysisJobRepositoryProvider.overrideWithValue(analysisJobRepo),
        aiAnalysisServiceProvider.overrideWithValue(aiService),
        questionAnalysisCoordinatorProvider
            .overrideWithValue(questionAnalysisCoordinator),
        aiLearningTaskCoordinatorProvider
            .overrideWithValue(aiLearningTaskCoordinator),
        imageStorageServiceProvider.overrideWithValue(ImageStorageService()),
        questionClassificationRunnerProvider.overrideWith((ref) {
          return (List<QuestionRecord> records) async {
            for (final record in records) {
              try {
                final subjectId = record.subjectId;
                if (subjectId == null || subjectId.isEmpty) continue;
                final existing = await (db.select(db.questionKnowledgePoints)
                      ..where((t) => t.questionId.equals(record.id)))
                    .get();
                if (existing.isNotEmpty) continue;
                final profile = StudentProfile.parse(
                  await settingsRepo.getString(StudentProfile.settingsKey),
                );
                final term = profile.isConfigured
                    ? SchoolCalendar.resolve(
                        DateTime.now(), profile.enrollmentYear)
                    : null;
                await classificationService.classify(
                  questionId: record.id,
                  subjectId: subjectId,
                  questionText: record.extractedQuestionText,
                  subjectName: record.subject.label,
                  grade: term?.grade,
                  semester: term?.semester,
                );
              } catch (_) {
                // 分类失败不影响已保存的错题；下次可手动重新分类。
              }
            }
          };
        }),
      ],
      child: Consumer(
        builder: (context, ref, _) {
          final display = ref.watch(displaySettingsProvider);
          final themeMode = ref.watch(themeModeProvider);
          // 墨水屏模式下强制浅色高对比主题：深色主题在 Kaleido 屏上灰雾严重。
          final effectiveThemeMode =
              display.einkMode ? ThemeMode.light : themeMode;
          return MaterialApp.router(
            title: 'AI错题本',
            theme: buildAppTheme(display),
            darkTheme: buildDarkTheme(),
            themeMode: effectiveThemeMode,
            routerConfig: router,
            debugShowCheckedModeBanner: false,
            scrollBehavior: display.einkMode
                ? const EinkScrollBehavior()
                : const MaterialScrollBehavior(),
            builder: (context, child) {
              final mediaQuery = MediaQuery.of(context);
              return MediaQuery(
                data: mediaQuery.copyWith(
                  // 全局字号独立于系统设置，便于墨水屏平板统一放大正文。
                  textScaler: TextScaler.linear(display.textScale),
                  // 墨水屏上禁用隐式动画，避免整屏刷新时的残影。
                  disableAnimations: display.einkMode,
                ),
                child: child ?? const SizedBox.shrink(),
              );
            },
          );
        },
      ),
    ),
  );

  unawaited(analysisJobExecutor.initialize());
}

class ScaffoldWithNavBar extends StatelessWidget {
  const ScaffoldWithNavBar({required this.navigationShell, super.key});
  final StatefulNavigationShell navigationShell;

  static const _items = <({IconData icon, IconData selectedIcon, String label})>[
    (icon: CupertinoIcons.house, selectedIcon: CupertinoIcons.house_fill, label: '首页'),
    (icon: CupertinoIcons.book, selectedIcon: CupertinoIcons.book_fill, label: '错题本'),
    (
      icon: CupertinoIcons.arrow_2_circlepath,
      selectedIcon: CupertinoIcons.arrow_2_circlepath,
      label: '复习'
    ),
    (icon: CupertinoIcons.gear, selectedIcon: CupertinoIcons.gear_solid, label: '设置'),
  ];

  @override
  Widget build(BuildContext context) {
    final layout = AppLayout.of(context);
    final eink = isEinkMode(context);

    // 宽屏 / 横屏：左侧导航栏（宽 96），内容区居中限制最大宽度。
    if (layout.useNavigationRail) {
      return Scaffold(
        backgroundColor: AppColors.paper,
        body: Row(
          children: [
            Container(
              width: AppLayoutTokens.navigationRailWidth,
              decoration: const BoxDecoration(
                color: AppColors.paper,
                border: Border(
                  right: BorderSide(
                    color: AppColors.border,
                    width: AppBorderWidths.thin,
                  ),
                ),
              ),
              child: NavigationRail(
                selectedIndex: navigationShell.currentIndex,
                onDestinationSelected: (int index) =>
                    navigationShell.goBranch(index),
                backgroundColor: AppColors.paper,
                labelType: NavigationRailLabelType.all,
                useIndicator: !eink,
                indicatorColor: AppColors.infoBg,
                selectedIconTheme: const IconThemeData(
                  color: AppColors.primary,
                  size: 26,
                ),
                unselectedIconTheme: const IconThemeData(
                  color: AppColors.inkSecondary,
                  size: 26,
                ),
                selectedLabelTextStyle: AppTextStyles.label(
                  color: AppColors.primary,
                ).copyWith(fontWeight: FontWeight.w700),
                unselectedLabelTextStyle:
                    AppTextStyles.label(color: AppColors.inkSecondary),
                destinations: [
                  for (final item in _items)
                    NavigationRailDestination(
                      icon: Icon(item.icon),
                      selectedIcon: Icon(item.selectedIcon),
                      label: Text(item.label),
                    ),
                ],
              ),
            ),
            Expanded(child: navigationShell),
          ],
        ),
      );
    }

    // 竖屏 / 紧凑：底部导航。
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: navigationShell,
      bottomNavigationBar: NavigationBar(
        backgroundColor: AppColors.paper,
        selectedIndex: navigationShell.currentIndex,
        onDestinationSelected: (int index) => navigationShell.goBranch(index),
        // 墨水屏关掉指示器的滑动补间动画。
        animationDuration:
            eink ? Duration.zero : const Duration(milliseconds: 300),
        destinations: [
          for (final item in _items)
            NavigationDestination(
              icon: Icon(item.icon),
              selectedIcon: Icon(item.selectedIcon),
              label: item.label,
            ),
        ],
      ),
    );
  }
}
