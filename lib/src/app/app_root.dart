import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:smart_wrong_notebook/src/app/database_error_screen.dart';
import 'package:smart_wrong_notebook/src/app/layout/app_layout.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/app/theme/app_theme.dart';
import 'package:smart_wrong_notebook/src/app/theme/design_tokens.dart';
import 'package:smart_wrong_notebook/src/app/theme/display_settings.dart';
import 'package:smart_wrong_notebook/src/app/theme/eink_theme.dart';
import 'package:smart_wrong_notebook/src/core/diagnostics/analysis_stream_hub.dart';
import 'package:smart_wrong_notebook/src/data/files/image_storage_service.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/repositories/ai_usage_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_ai_conversation_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_analysis_job_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_question_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_settings_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/data/security/secret_store.dart';
import 'package:smart_wrong_notebook/src/data/services/ai_learning_task_coordinator.dart';
import 'package:smart_wrong_notebook/src/data/services/ai_key_migration_service.dart';
import 'package:smart_wrong_notebook/src/data/services/app_analysis_job_runner.dart';
import 'package:smart_wrong_notebook/src/data/services/backup_service.dart';
import 'package:smart_wrong_notebook/src/data/services/image_orientation_migration_service.dart';
import 'package:smart_wrong_notebook/src/data/services/legacy_classification_migrator.dart';
import 'package:smart_wrong_notebook/src/data/services/material_service.dart';
import 'package:smart_wrong_notebook/src/data/services/question_analysis_coordinator.dart';
import 'package:smart_wrong_notebook/src/data/services/seed_importer.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/student_profile.dart';
import 'package:smart_wrong_notebook/src/domain/services/analysis_job_queue_executor.dart';
import 'package:smart_wrong_notebook/src/domain/services/question_classification_service.dart';
import 'package:smart_wrong_notebook/src/domain/services/school_calendar.dart';
import 'package:smart_wrong_notebook/src/features/analysis/presentation/analysis_loading_screen.dart';
import 'package:smart_wrong_notebook/src/features/analysis/presentation/analysis_result_screen.dart';
import 'package:smart_wrong_notebook/src/features/analysis/presentation/exercise_practice_screen.dart';
import 'package:smart_wrong_notebook/src/features/analysis/presentation/question_text_correction_screen.dart';
import 'package:smart_wrong_notebook/src/features/analysis/presentation/subject_analysis_screen.dart';
import 'package:smart_wrong_notebook/src/features/capture/presentation/image_crop_screen.dart';
import 'package:smart_wrong_notebook/src/features/capture/presentation/capture_orientation.dart';
import 'package:smart_wrong_notebook/src/features/capture/presentation/question_correction_screen.dart';
import 'package:smart_wrong_notebook/src/features/home/presentation/home_screen.dart';
import 'package:smart_wrong_notebook/src/features/materials/presentation/material_capture_screen.dart';
import 'package:smart_wrong_notebook/src/features/notebook/presentation/inbox_screen.dart';
import 'package:smart_wrong_notebook/src/features/notebook/presentation/notebook_screen.dart';
import 'package:smart_wrong_notebook/src/features/notebook/presentation/question_detail_screen.dart';
import 'package:smart_wrong_notebook/src/features/ocr/presentation/question_save_confirmation_screen.dart';
import 'package:smart_wrong_notebook/src/features/ocr/presentation/question_split_confirmation_screen.dart';
import 'package:smart_wrong_notebook/src/features/onboarding/presentation/onboarding_screen.dart';
import 'package:smart_wrong_notebook/src/features/papers/presentation/paper_list_screen.dart';
import 'package:smart_wrong_notebook/src/features/review/presentation/review_history_screen.dart';
import 'package:smart_wrong_notebook/src/features/review/presentation/review_screen.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/about_screen.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/data_management_screen.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/display_settings_screen.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/prompt_settings_screen.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/provider_config_screen.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/seed_audit_screen.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/settings_screen.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/student_profile_screen.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/subject_management_screen.dart';

typedef DatabaseOpener = Future<AppDatabase> Function();
typedef DiagnosticsExporter = Future<String> Function(String content);

/// 应用根部件：先真实打开数据库，成功后才进入可写应用。
///
/// 数据库打开失败时只渲染 [DatabaseErrorScreen]（重试 / 导出诊断信息 /
/// 从备份恢复），绝不退回内存数据库继续运行（P0-2）。
class AppRoot extends StatefulWidget {
  const AppRoot({
    super.key,
    this.databaseOpener,
    this.diagnosticsExporter,
    this.datetime,
  });

  final DatabaseOpener? databaseOpener;
  final DiagnosticsExporter? diagnosticsExporter;
  final DateTime? datetime;

  @override
  State<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<AppRoot> {
  bool _loading = true;
  Object? _error;
  String? _notice;
  Widget? _application;
  final GlobalKey<NavigatorState> _errorNavigatorKey =
      GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    _openAndBuild();
  }

  Future<AppDatabase> _openDatabase() async {
    final opener = widget.databaseOpener;
    if (opener != null) return opener();
    return AppDatabase.openConnected();
  }

  Future<void> _openAndBuild() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
        _notice = null;
      });
    }
    try {
      final db = await _openDatabase();
      final application = await _buildApplication(db);
      if (!mounted) {
        await db.close();
        return;
      }
      setState(() {
        _application = application;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _application = null;
        _error = error;
      });
    }
  }

  Future<void> _retry() async {
    await _openAndBuild();
  }

  Future<void> _exportDiagnostics() async {
    final error = _error;
    if (error == null) return;
    final content = buildDatabaseDiagnostics(
      error,
      widget.datetime ?? DateTime.now(),
    );
    try {
      final exporter = widget.diagnosticsExporter;
      final path = exporter != null
          ? await exporter(content)
          : await _writeDiagnosticsFile(content);
      if (!mounted) return;
      setState(() => _notice = '诊断信息已导出：$path');
    } catch (e) {
      if (!mounted) return;
      setState(() => _notice = '诊断信息导出失败：${e.runtimeType}');
    }
  }

  Future<String> _writeDiagnosticsFile(String content) async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File(
      p.join(
        dir.path,
        'database_diagnostics_${DateTime.now().millisecondsSinceEpoch}.txt',
      ),
    );
    await file.writeAsString(content);
    return file.path;
  }

  Future<void> _showRestoreBackupDialog() async {
    if (!mounted) return;
    final dialogContextSource = _errorNavigatorKey.currentContext;
    if (dialogContextSource == null) return;
    final shouldPick = await showDialog<bool>(
      context: dialogContextSource,
      builder: (dialogContext) => AlertDialog(
        title: const Text('从备份恢复'),
        content: const Text(
          '当前数据库无法打开。请选择此前导出的备份文件（.gz/.zip）。\n\n'
          '恢复前会先把现有数据库文件改名保留；先校验备份内容，校验通过后才替换写入；'
          '若恢复中途失败，会自动还原原数据库文件。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('选择备份文件'),
          ),
        ],
      ),
    );
    if (shouldPick != true) return;
    await _pickAndRestoreBackup();
  }

  Future<void> _pickAndRestoreBackup() async {
    FilePickerResult? result;
    try {
      result = await FilePicker.platform.pickFiles(
        withData: true,
        type: FileType.custom,
        allowedExtensions: const <String>['gz', 'zip', 'backup'],
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _notice = '无法打开文件选择器：${e.runtimeType}');
      return;
    }
    if (result == null || result.files.isEmpty) return;
    final bytes = result.files.first.bytes;
    if (bytes == null) {
      if (!mounted) return;
      setState(() => _notice = '无法读取所选备份文件');
      return;
    }
    await _restoreDatabaseFromBytes(bytes);
  }

  Future<void> _restoreDatabaseFromBytes(Uint8List bytes) async {
    if (mounted) {
      setState(() {
        _loading = true;
        _notice = null;
      });
    }
    String? dbPath;
    final moved = <String, String>{};
    final cleanupErrors = <String>[];
    AppDatabase? freshDb;
    try {
      dbPath = await AppDatabase.defaultDatabasePath();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      for (final suffix in const <String>['', '-wal', '-shm']) {
        final existing = File('$dbPath$suffix');
        if (await existing.exists()) {
          final backupPath = '$dbPath.before-restore-$stamp$suffix';
          await existing.rename(backupPath);
          moved['$dbPath$suffix'] = backupPath;
        }
      }
      freshDb = await AppDatabase.openConnected(path: dbPath);
      // 先完整校验备份，再替换数据库；校验失败时 restoreBackup 抛异常，
      // 下面的 rollback 会把原数据库文件还原。
      await BackupService(freshDb).restoreBackup(bytes);
      final application = await _buildApplication(freshDb);
      if (!mounted) return;
      setState(() {
        _application = application;
        _loading = false;
        _error = null;
        _notice = null;
      });
    } catch (error) {
      if (freshDb != null) {
        try {
          await freshDb.close();
        } catch (closeError) {
          cleanupErrors.add('关闭新数据库失败：${closeError.runtimeType}');
        }
      }
      if (dbPath != null) {
        for (final suffix in const <String>['', '-wal', '-shm']) {
          final created = File('$dbPath$suffix');
          try {
            if (await created.exists()) await created.delete();
          } catch (deleteError) {
            cleanupErrors.add('清理新数据库残留失败：${deleteError.runtimeType}');
          }
        }
        for (final entry in moved.entries) {
          final backup = File(entry.value);
          try {
            if (await backup.exists()) await backup.rename(entry.key);
          } catch (renameError) {
            cleanupErrors.add('还原原数据库失败：${renameError.runtimeType}');
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _loading = false;
        _application = null;
        _error = error;
        _notice = '从备份恢复失败，原数据库文件已尽量还原'
            '${cleanupErrors.isEmpty ? '' : '（清理告警：${cleanupErrors.join('；')}）'}：'
            '${databaseErrorMessage(error)}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(DisplaySettings.defaults),
        home: const Scaffold(
          key: ValueKey('app-loading'),
          body: Center(child: CircularProgressIndicator()),
        ),
      );
    }
    final error = _error;
    if (error != null) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        navigatorKey: _errorNavigatorKey,
        theme: buildAppTheme(DisplaySettings.defaults),
        home: DatabaseErrorScreen(
          error: error,
          notice: _notice,
          onRetry: _retry,
          onExportDiagnostics: _exportDiagnostics,
          onRestoreFromBackup: _showRestoreBackupDialog,
        ),
      );
    }
    return _application ?? const SizedBox.shrink();
  }

  Future<Widget> _buildApplication(AppDatabase db) async {
    final startupWarnings = <String>[];
    // 首次启动导入 CN 知识点体系种子；失败不阻塞应用，但必须让用户可见，
    // 下次启动 SeedImporter 会按版本/哈希自愈重试。
    try {
      await SeedImporter(db).ensureImported();
    } catch (error) {
      startupWarnings.add('知识点种子导入失败（$error），可在「设置 → 关于与数据来源」校验并修复种子数据');
    }
    try {
      await LegacyClassificationMigrator(db).migrate();
    } catch (error) {
      startupWarnings.add('旧分类迁移失败（${error.runtimeType}），应用继续启动');
    }
    final secretStore = FlutterSecureSecretStore();
    try {
      await AiKeyMigrationService(db, secretStore: secretStore).migrate();
    } catch (error) {
      startupWarnings.add('AI Key 加密迁移失败（${error.runtimeType}），下次启动会自动重试');
    }
    // U6：存量原图方向迁移改后台分批执行，不阻塞首启；失败记录仍持久化并提示。
    final messengerKey = GlobalKey<ScaffoldMessengerState>();
    final imageOrientationMigration =
        ImageOrientationMigrationService(db).scheduleStartupMigration();
    if (imageOrientationMigration != null) {
      unawaited(imageOrientationMigration.then((report) {
        if (report.failed <= 0) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          messengerKey.currentState?.showSnackBar(
            SnackBar(
              content: Text(
                '有 ${report.failed} 张旧图片方向校正失败（已记录，下次启动会继续重试）',
              ),
            ),
          );
        });
      }).catchError((Object error) {
        debugPrint('[AppRoot] 旧图片方向迁移失败：$error');
        WidgetsBinding.instance.addPostFrameCallback((_) {
          messengerKey.currentState?.showSnackBar(
            SnackBar(
              content: Text(
                '旧图片方向迁移失败（${error.runtimeType}），下次启动会自动重试',
              ),
            ),
          );
        });
      }));
    }
    final settingsRepo = DriftSettingsRepository(db, secretStore: secretStore);
    final questionRepo = DriftQuestionRepository(
      db,
      profileLoader: () async => StudentProfile.parse(
        await settingsRepo.getString(StudentProfile.settingsKey),
      ),
    );
    final aiConversationRepo = DriftAiConversationRepository(db);
    final taxonomyRepo = TaxonomyRepository(db);
    final aiUsageRecorder = DriftAiUsageRecorder(db);
    final aiService = AiAnalysisService(
      settingsRepository: settingsRepo,
      questionRepository: questionRepo,
      deferConsistencyReview: true,
      taxonomy: taxonomyRepo,
      usageRecorder: aiUsageRecorder,
      materialContextLoader: (materialId) =>
          MaterialService(db).contextText(materialId),
    );
    final classificationService = QuestionClassificationService(
      db: db,
      taxonomy: taxonomyRepo,
      settingsRepository: settingsRepo,
      usageRecorder: aiUsageRecorder,
    );
    final analysisJobRepo = DriftAnalysisJobRepository(db);
    final analysisJobExecutor = AnalysisJobQueueExecutor(
      repository: analysisJobRepo,
      runner: AppAnalysisJobRunner(
        aiService,
        questionRepository: questionRepo,
        analysisJobRepository: analysisJobRepo,
        onPartialAnalysis: (questionId, partial) {
          AnalysisStreamHub.partial(questionId, partial);
        },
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
      redirect: (context, state) {
        unawaited(
          CaptureOrientationSession.onRouteChanged(state.matchedLocation),
        );
        return null;
      },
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
                      path: 'about', builder: (_, __) => const AboutScreen()),
                  GoRoute(
                      path: 'seed-audit',
                      builder: (_, __) => const SeedAuditScreen()),
                  GoRoute(
                      path: 'inbox', builder: (_, __) => const InboxScreen()),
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
            builder: (context, state) =>
                const QuestionSaveConfirmationScreen()),
        GoRoute(
            path: '/capture/split-confirmation',
            builder: (context, state) =>
                const QuestionSplitConfirmationScreen()),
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
      final messenger = messengerKey.currentState;
      if (startupWarnings.isNotEmpty && messenger != null) {
        messenger.showSnackBar(
          SnackBar(content: Text(startupWarnings.join('；'))),
        );
      }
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
          if (!mounted) return;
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
      } catch (error) {
        final currentMessenger = messengerKey.currentState;
        if (currentMessenger != null) {
          currentMessenger.showSnackBar(
            SnackBar(content: Text('启动检查失败：${error.runtimeType}')),
          );
        }
      }
    });

    unawaited(analysisJobExecutor.initialize());

    return ProviderScope(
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
          final imagePostProcessor =
              ref.read(questionImagePostProcessorProvider);
          return (List<QuestionRecord> records) async {
            for (final record in records) {
              final existing = await (db.select(db.questionKnowledgePoints)
                    ..where((t) => t.questionId.equals(record.id)))
                  .get();
              if (existing.isEmpty) {
                try {
                  // 保存后从数据库读取 subjectId（含刚回填的值）与完整解析上下文再分类。
                  await classificationService.classifySavedQuestion(record.id);
                } catch (error) {
                  // 分类异常必须进入用户可见的待整理，不允许静默丢失。
                  await classificationService.recordFailure(record.id, error);
                }
              }
              // C1：图片后处理统一放在分类/待整理状态确定之后。
              // 分类异常（含待整理）由后处理器检查数据库状态决定是否保留原图。
              try {
                await imagePostProcessor.processQuestion(record.id);
              } catch (error) {
                debugPrint('图片后处理失败 ${record.id}: $error');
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
            scaffoldMessengerKey: messengerKey,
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
    );
  }
}

class ScaffoldWithNavBar extends StatelessWidget {
  const ScaffoldWithNavBar({required this.navigationShell, super.key});
  final StatefulNavigationShell navigationShell;

  static const _items =
      <({IconData icon, IconData selectedIcon, String label})>[
    (
      icon: CupertinoIcons.house,
      selectedIcon: CupertinoIcons.house_fill,
      label: '首页'
    ),
    (
      icon: CupertinoIcons.book,
      selectedIcon: CupertinoIcons.book_fill,
      label: '错题本'
    ),
    (
      icon: CupertinoIcons.arrow_2_circlepath,
      selectedIcon: CupertinoIcons.arrow_2_circlepath,
      label: '复习'
    ),
    (
      icon: CupertinoIcons.gear,
      selectedIcon: CupertinoIcons.gear_solid,
      label: '设置'
    ),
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
