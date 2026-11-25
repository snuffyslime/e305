/// Material 3 Expressive Moderator, Staff, BD Staff, and Admin Workbench
/// screens built on top of [StaffModerationApi].
library;

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/accounts/account_repository.dart';
import '../../data/accounts/site_account.dart';
import '../../data/accounts/user_permissions.dart';
import '../../data/api/e621_api_client.dart';
import '../../data/cache/image_cache_service.dart';
import '../../data/security/network_security.dart';
import '../../data/listings/site_listings_models.dart' show DMailItem;
import '../../data/settings/app_settings.dart';
import '../../data/social/tickets_news_mascots_api.dart';
import '../../data/social/user_profile_api.dart';
import '../../data/staff/staff_moderation_api.dart';
import '../../data/storage/app_storage_service.dart';
import '../../data/tools/tagger_uploader_tools_api.dart'
    show TaggerUploaderToolsApi, TakedownItem;
import '../listings/listing_scaffold_widgets.dart';
import '../widgets/dialog_controller_scope.dart';
import '../widgets/dtext_composer_field.dart';
import '../widgets/dtext_view.dart';
import '../widgets/expressive_ui.dart';
import 'janitor_workbench_screens.dart';
import 'staff_modqueue_screen.dart';

// =============================================================================
// 1. STAFF WORKBENCH HUB SCREEN
// =============================================================================

/// Identifier for every tool hosted inside [StaffWorkbenchHubScreen].
enum StaffWorkbenchTool {
  modqueue,
  replacements,
  appeals,
  disapprovals,
  bulkReowner,
  tickets,
  editHistories,
  voteAudit,
  userLookup,
  staffNotes,
  staffWikis,
  staffFiles,
  voteTrends,
  automodDmails,
  takedowns,
  adminGovernance,
}

class _StaffToolSpec {
  const _StaffToolSpec({
    required this.tool,
    required this.tileKey,
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final StaffWorkbenchTool tool;
  final ValueKey<String> tileKey;
  final IconData icon;
  final String title;
  final String subtitle;
}

class _StaffToolSectionSpec {
  const _StaffToolSectionSpec({
    required this.sectionKey,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.tools,
  });

  final ValueKey<String> sectionKey;
  final IconData icon;
  final String title;
  final String subtitle;
  final List<_StaffToolSpec> tools;
}

/// Categorized Material 3 Expressive Staff Control Center dynamically gated by
/// [UserPermissions] (`canModerateQueue`, `isStaff`, `isJanitorPlus`,
/// `isModeratorPlus`, `isBdStaff`, `isAdmin`).
///
/// On wide screens (`width >= 840` or a vertical foldable hinge), renders a
/// two-pane master-detail layout with a scrollable left menu rail and the live
/// selected staff tool on the right. On narrow phones (`< 840dp`), renders the
/// single-column hub list and pushes each tool inside Staff Workbench.
class StaffWorkbenchHubScreen extends StatefulWidget {
  const StaffWorkbenchHubScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.permissions,
    this.permissionsController,
    this.storageService,
    this.imageCacheService,
    this.settingsRepository,
    this.initialTool,
    this.onOpenAccountSwitcher,
    this.onOpenPendingPosts,
    this.onOpenModqueue,
    this.onOpenPostReplacements,
    this.onOpenPostAppeals,
    this.onOpenPostDisapprovals,
    this.onOpenPostId,
    this.onOpenUser,
    this.onOpenTagSearch,
    this.onOpenWiki,
    this.onOpenUrl,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;

  /// Explicit permissions snapshot (used when [permissionsController] is null).
  final UserPermissions? permissions;

  /// Optional live permissions controller that triggers rebuilds on account or
  /// role changes.
  final UserPermissionsController? permissionsController;

  /// Optional storage service passed to [StaffFilesScreen] and [PostViewerScreen].
  final AppStorageService? storageService;

  /// Optional image cache service passed to [StaffModqueueScreen] and
  /// [PostReplacementsQueueScreen].
  final ImageCacheService? imageCacheService;

  /// Optional settings repository enabling direct [PostViewerScreen] launch
  /// from [StaffModqueueScreen].
  final SettingsRepository? settingsRepository;

  /// Optional initially selected tool in wide two-pane mode.
  final StaffWorkbenchTool? initialTool;

  final VoidCallback? onOpenAccountSwitcher;
  final VoidCallback? onOpenPendingPosts;
  final VoidCallback? onOpenModqueue;
  final VoidCallback? onOpenPostReplacements;
  final VoidCallback? onOpenPostAppeals;
  final VoidCallback? onOpenPostDisapprovals;
  final void Function(int postId)? onOpenPostId;
  final void Function(String idOrName)? onOpenUser;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String title)? onOpenWiki;
  final Future<bool> Function(Uri uri)? onOpenUrl;

  @override
  State<StaffWorkbenchHubScreen> createState() =>
      _StaffWorkbenchHubScreenState();
}

class _StaffWorkbenchHubScreenState extends State<StaffWorkbenchHubScreen> {
  static const double _twoPaneBreakpoint = 840.0;
  static const double _leftRailWidth = 332.0;

  StaffWorkbenchTool? _selectedTool;

  UserPermissions get _effectivePermissions =>
      widget.permissionsController?.permissions ??
      widget.permissions ??
      const UserPermissions.anonymous();

  @override
  void initState() {
    super.initState();
    _selectedTool = widget.initialTool;
  }

  List<_StaffToolSectionSpec> _buildSections(UserPermissions perms) {
    final sections = <_StaffToolSectionSpec>[];

    if (perms.canModerateQueue || perms.isJanitorPlus) {
      final queueTools = <_StaffToolSpec>[
        if (perms.canModerateQueue)
          const _StaffToolSpec(
            tool: StaffWorkbenchTool.modqueue,
            tileKey: ValueKey('staff_hub_tile_pending'),
            icon: Icons.hourglass_top_rounded,
            title: 'Pending Posts & Modqueue',
            subtitle: 'Review pending and flagged uploads',
          ),
        if (perms.canModerateQueue || perms.isJanitorPlus)
          const _StaffToolSpec(
            tool: StaffWorkbenchTool.replacements,
            tileKey: ValueKey('staff_hub_tile_replacements'),
            icon: Icons.swap_horiz_rounded,
            title: 'Post Replacements',
            subtitle: 'Approve, reject, promote, or transfer',
          ),
        if (perms.isJanitorPlus)
          const _StaffToolSpec(
            tool: StaffWorkbenchTool.appeals,
            tileKey: ValueKey('staff_hub_tile_appeals'),
            icon: Icons.gavel_rounded,
            title: 'Post Appeals',
            subtitle: 'Claim and resolve deletion/flag appeals',
          ),
        if (perms.canModerateQueue)
          const _StaffToolSpec(
            tool: StaffWorkbenchTool.disapprovals,
            tileKey: ValueKey('staff_hub_tile_disapprovals'),
            icon: Icons.thumb_down_alt_outlined,
            title: 'Post Disapprovals',
            subtitle: 'Browse colleague disapproval reasons',
          ),
        if (perms.isStaff)
          const _StaffToolSpec(
            tool: StaffWorkbenchTool.bulkReowner,
            tileKey: ValueKey('staff_hub_tile_bulk_reowner'),
            icon: Icons.manage_accounts_rounded,
            title: 'Bulk Reowner & Stuck DNP',
            subtitle: 'Reassign post uploaders or fix DNP tags',
          ),
      ];
      if (queueTools.isNotEmpty) {
        sections.add(
          _StaffToolSectionSpec(
            sectionKey: const ValueKey('staff_hub_section_queues'),
            icon: Icons.fact_check_rounded,
            title: 'Approval & Janitor Queues',
            subtitle: 'Pending posts, replacements, flags & appeals',
            tools: queueTools,
          ),
        );
      }
    }

    if (perms.isModeratorPlus) {
      sections.add(
        const _StaffToolSectionSpec(
          sectionKey: ValueKey('staff_hub_section_moderator'),
          icon: Icons.local_police_rounded,
          title: 'Moderator Tools',
          subtitle: 'Tickets, edit histories, vote audits & user actions',
          tools: [
            _StaffToolSpec(
              tool: StaffWorkbenchTool.tickets,
              tileKey: ValueKey('staff_hub_tile_tickets'),
              icon: Icons.confirmation_number_rounded,
              title: 'Ticket Moderation',
              subtitle: 'Claim, unclaim, and resolve user reports',
            ),
            _StaffToolSpec(
              tool: StaffWorkbenchTool.editHistories,
              tileKey: ValueKey('staff_hub_tile_edit_histories'),
              icon: Icons.difference_rounded,
              title: 'Edit Histories',
              subtitle: 'Inspect Blip, Comment & ForumPost revision diffs',
            ),
            _StaffToolSpec(
              tool: StaffWorkbenchTool.voteAudit,
              tileKey: ValueKey('staff_hub_tile_vote_audit'),
              icon: Icons.how_to_vote_rounded,
              title: 'Vote Audit & Locks',
              subtitle:
                  'Detect duplicate post/comment votes, batch lock or delete',
            ),
            _StaffToolSpec(
              tool: StaffWorkbenchTool.userLookup,
              tileKey: ValueKey('staff_hub_tile_user_tools'),
              icon: Icons.person_search_rounded,
              title: 'User Staff Lookup',
              subtitle:
                  'Open alt correlation, spammer cleanup & feedback tools',
            ),
          ],
        ),
      );
    }

    if (perms.isStaff || perms.isBdStaff) {
      final staffTools = <_StaffToolSpec>[
        if (perms.isStaff) ...const [
          _StaffToolSpec(
            tool: StaffWorkbenchTool.staffNotes,
            tileKey: ValueKey('staff_hub_tile_staff_notes'),
            icon: Icons.sticky_note_2_rounded,
            title: 'Staff Notes',
            subtitle: 'Internal user notes & system audit trail',
          ),
          _StaffToolSpec(
            tool: StaffWorkbenchTool.staffWikis,
            tileKey: ValueKey('staff_hub_tile_staff_wikis'),
            icon: Icons.menu_book_rounded,
            title: 'Staff Wikis',
            subtitle: 'Internal guidelines, claims, references & revisions',
          ),
          _StaffToolSpec(
            tool: StaffWorkbenchTool.staffFiles,
            tileKey: ValueKey('staff_hub_tile_staff_files'),
            icon: Icons.folder_shared_rounded,
            title: 'Staff Files',
            subtitle: 'Browse, upload, and manage internal staff files',
          ),
          _StaffToolSpec(
            tool: StaffWorkbenchTool.voteTrends,
            tileKey: ValueKey('staff_hub_tile_vote_trends'),
            icon: Icons.query_stats_rounded,
            title: 'Vote Trends Inspector',
            subtitle: 'Analyze voting anomalies across uploaders & tags',
          ),
          _StaffToolSpec(
            tool: StaffWorkbenchTool.automodDmails,
            tileKey: ValueKey('staff_hub_tile_automod_dmails'),
            icon: Icons.mark_email_read_rounded,
            title: 'Automod DMails',
            subtitle: 'Browse automated system moderation notices',
          ),
        ],
        if (perms.isBdStaff)
          const _StaffToolSpec(
            tool: StaffWorkbenchTool.takedowns,
            tileKey: ValueKey('staff_hub_tile_takedowns'),
            icon: Icons.gpp_maybe_rounded,
            title: 'Takedown Workbench',
            subtitle:
                'Match posts by IDs/tags, manage notes & process takedowns',
          ),
      ];
      if (staffTools.isNotEmpty) {
        sections.add(
          _StaffToolSectionSpec(
            sectionKey: const ValueKey('staff_hub_section_staff'),
            icon: Icons.badge_rounded,
            title: 'Staff & BD Staff Tools',
            subtitle: 'Internal notes, staff wikis, files, trends & takedowns',
            tools: staffTools,
          ),
        );
      }
    }

    if (perms.isAdmin) {
      sections.add(
        const _StaffToolSectionSpec(
          sectionKey: ValueKey('staff_hub_section_admin'),
          icon: Icons.admin_panel_settings_rounded,
          title: 'Admin Governance',
          subtitle: 'IP bans, email blacklists, trends, exceptions & news',
          tools: [
            _StaffToolSpec(
              tool: StaffWorkbenchTool.adminGovernance,
              tileKey: ValueKey('staff_hub_tile_admin_governance'),
              icon: Icons.tune_rounded,
              title: 'Admin Governance Console',
              subtitle:
                  'IP bans, email blacklists, trends admin, exception logs, IP/alt list & news CRUD',
            ),
          ],
        ),
      );
    }

    return sections;
  }

  StaffWorkbenchTool? _resolveSelectedTool(
    List<_StaffToolSectionSpec> sections,
  ) {
    final allowed = <StaffWorkbenchTool>[
      for (final section in sections)
        for (final spec in section.tools) spec.tool,
    ];
    if (allowed.isEmpty) return null;
    if (_selectedTool != null && allowed.contains(_selectedTool)) {
      return _selectedTool;
    }
    return allowed.first;
  }

  Widget _buildToolPage(
    StaffWorkbenchTool tool,
    UserPermissions perms,
    bool isPreview, {
    required bool embedded,
  }) {
    return switch (tool) {
      StaffWorkbenchTool.modqueue => StaffModqueueScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        permissions: perms,
        permissionsController: widget.permissionsController,
        settingsRepository: widget.settingsRepository,
        imageCacheService: widget.imageCacheService,
        storageService: widget.storageService,
        embedded: embedded,
        isPreviewMode: isPreview,
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        onOpenPostId: widget.onOpenPostId,
        onOpenUser: widget.onOpenUser,
        onOpenTagSearch: widget.onOpenTagSearch,
      ),
      StaffWorkbenchTool.replacements => PostReplacementsQueueScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        permissions: perms,
        permissionsController: widget.permissionsController,
        imageCacheService: widget.imageCacheService,
        embedded: embedded,
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        onOpenPostId: widget.onOpenPostId,
        onOpenUserName: widget.onOpenUser,
        onOpenUrl: widget.onOpenUrl,
      ),
      StaffWorkbenchTool.appeals => AppealsModerationScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        permissions: perms,
        permissionsController: widget.permissionsController,
        embedded: embedded,
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        onOpenPostId: widget.onOpenPostId,
        onOpenUserName: widget.onOpenUser,
        onOpenTagSearch: widget.onOpenTagSearch,
        onOpenWiki: widget.onOpenWiki,
        onOpenUrl: widget.onOpenUrl,
      ),
      StaffWorkbenchTool.disapprovals => PostDisapprovalsLogScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        permissions: perms,
        isPreviewMode: isPreview,
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        onOpenPostId: widget.onOpenPostId,
        onOpenUser: widget.onOpenUser,
      ),
      StaffWorkbenchTool.bulkReowner => _StaffMaintenanceToolsScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        isPreviewMode: isPreview,
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
      ),
      StaffWorkbenchTool.tickets => TicketModerationScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        permissions: perms,
        isPreviewMode: isPreview,
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        onOpenPostId: widget.onOpenPostId,
        onOpenUser: widget.onOpenUser,
        onOpenTagSearch: widget.onOpenTagSearch,
        onOpenWiki: widget.onOpenWiki,
        onOpenUrl: widget.onOpenUrl,
      ),
      StaffWorkbenchTool.editHistories => EditHistoriesScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        isPreviewMode: isPreview,
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
      ),
      StaffWorkbenchTool.voteAudit => VoteAuditModerationScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        permissions: perms,
        isPreviewMode: isPreview,
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        onOpenPostId: widget.onOpenPostId,
        onOpenUser: widget.onOpenUser,
      ),
      StaffWorkbenchTool.userLookup => _UserStaffLookupScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        permissions: perms,
        isPreviewMode: isPreview,
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        onOpenUser: widget.onOpenUser,
        onOpenTagSearch: widget.onOpenTagSearch,
      ),
      StaffWorkbenchTool.staffNotes => StaffNotesScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        isPreviewMode: isPreview,
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        onOpenUser: widget.onOpenUser,
      ),
      StaffWorkbenchTool.staffWikis => StaffWikisScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        permissions: perms,
        isPreviewMode: isPreview,
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
      ),
      StaffWorkbenchTool.staffFiles => StaffFilesScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        storageService: widget.storageService,
        isPreviewMode: isPreview,
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
      ),
      StaffWorkbenchTool.voteTrends => VoteTrendsScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        isPreviewMode: isPreview,
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        onOpenPostId: widget.onOpenPostId,
        onOpenUser: widget.onOpenUser,
        onOpenTagSearch: widget.onOpenTagSearch,
      ),
      StaffWorkbenchTool.automodDmails => _AutomodDmailsScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        isPreviewMode: isPreview,
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
      ),
      StaffWorkbenchTool.takedowns => TakedownWorkbenchScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        isPreviewMode: isPreview,
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        onOpenPostId: widget.onOpenPostId,
      ),
      StaffWorkbenchTool.adminGovernance => AdminGovernanceScreen(
        accountRepository: widget.accountRepository,
        apiClient: widget.apiClient,
        isPreviewMode: isPreview,
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        onOpenUser: widget.onOpenUser,
      ),
    };
  }

  void _handleNarrowToolTap(
    BuildContext context,
    StaffWorkbenchTool tool,
    UserPermissions perms,
    bool isPreview,
  ) {
    // Honor explicitly supplied external overrides if provided (e.g. legacy
    // unit tests), while opening every tool natively inside Staff Workbench
    // when no override is supplied.
    if (tool == StaffWorkbenchTool.modqueue) {
      if (widget.onOpenModqueue != null) {
        widget.onOpenModqueue!();
        return;
      }
      if (widget.onOpenPendingPosts != null) {
        widget.onOpenPendingPosts!();
        return;
      }
    } else if (tool == StaffWorkbenchTool.replacements &&
        widget.onOpenPostReplacements != null) {
      widget.onOpenPostReplacements!();
      return;
    } else if (tool == StaffWorkbenchTool.appeals &&
        widget.onOpenPostAppeals != null) {
      widget.onOpenPostAppeals!();
      return;
    } else if (tool == StaffWorkbenchTool.disapprovals &&
        widget.onOpenPostDisapprovals != null) {
      widget.onOpenPostDisapprovals!();
      return;
    }

    _push(
      context,
      _buildToolPage(tool, perms, isPreview, embedded: false),
    );
  }

  @override
  Widget build(BuildContext context) {
    final listenable = widget.permissionsController;
    if (listenable != null) {
      return ListenableBuilder(
        listenable: listenable,
        builder: (context, _) => _buildScaffold(context, _effectivePermissions),
      );
    }
    return _buildScaffold(context, _effectivePermissions);
  }

  Widget _buildScaffold(BuildContext context, UserPermissions perms) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasAnyAccess =
        perms.canModerateQueue || perms.isStaff || perms.isBdStaff;
    final isPreview = _isPreviewPermissions(
      perms,
      widget.permissionsController,
    );
    final sections = _buildSections(perms);
    final useTwoPane = shouldUseTwoPane(
      context,
      fallbackBreakpoint: _twoPaneBreakpoint,
    );
    final activeTool = _resolveSelectedTool(sections);

    return Scaffold(
      appBar: AppBar(title: const Text('Staff Workbench')),
      body: ListingSignInGate(
        accountRepository: widget.accountRepository,
        sectionTitle: 'Staff Workbench',
        description:
            'Sign in with a Staff, Approver, Moderator, BD Staff, or Admin '
            'account to access moderation tools.',
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        signedInChild: !hasAnyAccess || activeTool == null
            ? Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: KeyedSubtree(
                      key: const ValueKey('staff_hub_no_access_card'),
                      child: Card(
                        elevation: 0,
                        color: colors.surfaceContainerLow,
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: ExpressiveEmptyState(
                            icon: Icons.shield_outlined,
                            title: 'Staff permissions required',
                            subtitle:
                                'Current role: ${perms.levelString} '
                                '(Level ${perms.level}).',
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              )
            : useTwoPane
            ? HingeAwareTwoPane(
                key: const ValueKey('staff_workbench_two_pane'),
                fallbackLeftWidth: _leftRailWidth,
                showDivider: true,
                left: _buildMasterRail(
                  context,
                  perms: perms,
                  isPreview: isPreview,
                  sections: sections,
                  activeTool: activeTool,
                ),
                right: StaffEmbeddedPaneScope(
                  embedded: true,
                  child: KeyedSubtree(
                    key: ValueKey(
                      'staff_workbench_detail_pane_${activeTool.name}',
                    ),
                    child: _buildToolPage(
                      activeTool,
                      perms,
                      isPreview,
                      embedded: true,
                    ),
                  ),
                ),
              )
            : ListView(
                key: const ValueKey('staff_hub_list'),
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
                children: [
                  _buildRoleBanner(context, perms),
                  for (final section in sections) ...[
                    const SizedBox(height: 24),
                    AppSectionHeader(
                      key: section.sectionKey,
                      icon: section.icon,
                      title: section.title,
                      subtitle: section.subtitle,
                    ),
                    const SizedBox(height: 8),
                    _StaffToolCardGroup(
                      children: [
                        for (final spec in section.tools)
                          _StaffToolTile(
                            key: spec.tileKey,
                            icon: spec.icon,
                            title: spec.title,
                            subtitle: spec.subtitle,
                            onTap: () => _handleNarrowToolTap(
                              context,
                              spec.tool,
                              perms,
                              isPreview,
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
      ),
    );
  }

  Widget _buildMasterRail(
    BuildContext context, {
    required UserPermissions perms,
    required bool isPreview,
    required List<_StaffToolSectionSpec> sections,
    required StaffWorkbenchTool activeTool,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      key: const ValueKey('staff_workbench_left_rail'),
      color: colors.surfaceContainerLow,
      child: ListView(
        key: const ValueKey('staff_hub_rail_list'),
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        children: [
          _buildRoleBanner(context, perms, compact: true),
          for (final section in sections) ...[
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: AppSectionHeader(
                key: section.sectionKey,
                variant: AppSectionHeaderVariant.groupLabel,
                title: section.title,
              ),
            ),
            const SizedBox(height: 4),
            for (final spec in section.tools) ...[
              _StaffRailTile(
                key: spec.tileKey,
                icon: spec.icon,
                title: spec.title,
                selected: spec.tool == activeTool,
                onTap: () {
                  if (_selectedTool == spec.tool) return;
                  setState(() => _selectedTool = spec.tool);
                },
              ),
              const SizedBox(height: 4),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildRoleBanner(
    BuildContext context,
    UserPermissions perms, {
    bool compact = false,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isPreview = _isPreviewPermissions(
      perms,
      widget.permissionsController,
    );
    final badges = <String>[
      if (perms.canApprovePosts) 'Approver',
      if (perms.isStaff) 'Staff',
      if (perms.isJanitorPlus) 'Janitor+',
      if (perms.isModeratorPlus) 'Moderator+',
      if (perms.isBdStaff) 'BD Staff',
      if (perms.isBdAuditor) 'BD Auditor',
      if (perms.isAdmin) 'Admin',
    ];

    return Card(
      key: const ValueKey('staff_hub_role_banner'),
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.primaryContainer,
      child: Padding(
        padding: EdgeInsets.all(compact ? 12 : 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: colors.primary,
                  foregroundColor: colors.onPrimary,
                  child: Icon(
                    isPreview
                        ? Icons.visibility_outlined
                        : Icons.verified_user_rounded,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            perms.username ??
                                widget.accountRepository.activeAccount?.username ??
                                'Staff Account',
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: colors.onPrimaryContainer,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (isPreview)
                            const AppStatusPill(
                              key: ValueKey('staff_hub_preview_badge'),
                              label: 'Preview Mode',
                              tone: AppStatusTone.tertiary,
                            ),
                        ],
                      ),
                      Text(
                        '${perms.levelString} • Level ${perms.level}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onPrimaryContainer.withValues(
                            alpha: 0.85,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (isPreview) ...[
              const SizedBox(height: 12),
              const KeyedSubtree(
                key: ValueKey('staff_hub_preview_notice'),
                child: ExpressiveBannerCard(
                  tone: ExpressiveBannerTone.info,
                  message:
                      'Staff Preview Mode unlocks staff screens locally so you can '
                      'explore the UI. Live server requests still require real '
                      'staff permissions on e621/e926.',
                ),
              ),
            ],
            if (!compact && badges.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final badge in badges)
                    AppStatusPill(
                      label: badge,
                      tone: AppStatusTone.neutral,
                      backgroundColor: colors.surface.withValues(alpha: 0.85),
                      foregroundColor: colors.onSurface,
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _push(BuildContext context, Widget screen) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
  }
}

class _StaffRailTile extends StatelessWidget {
  const _StaffRailTile({
    super.key,
    required this.icon,
    required this.title,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(28),
    );

    return Semantics(
      selected: selected,
      button: true,
      label: title,
      child: Material(
        color: selected ? colors.secondaryContainer : Colors.transparent,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          customBorder: shape,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: 22,
                    color: selected ? colors.primary : colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: selected
                            ? colors.onSecondaryContainer
                            : colors.onSurface,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// 1A. BULK REOWNER & STUCK DNP MAINTENANCE SCREEN (Staff+)
// =============================================================================

class _StaffMaintenanceToolsScreen extends StatefulWidget {
  const _StaffMaintenanceToolsScreen({
    required this.accountRepository,
    required this.apiClient,
    this.isPreviewMode = false,
    this.onOpenAccountSwitcher,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final bool isPreviewMode;
  final VoidCallback? onOpenAccountSwitcher;

  @override
  State<_StaffMaintenanceToolsScreen> createState() =>
      _StaffMaintenanceToolsScreenState();
}

class _StaffMaintenanceToolsScreenState
    extends State<_StaffMaintenanceToolsScreen> {
  final _newOwnerController = TextEditingController();
  final _searchController = TextEditingController();
  final _dnpController = TextEditingController();
  bool _reownerVersions = false;
  bool _postEvents = false;
  bool _busy = false;

  StaffModerationApi get _staffApi => StaffModerationApi(widget.apiClient);

  @override
  void dispose() {
    _newOwnerController.dispose();
    _searchController.dispose();
    _dnpController.dispose();
    super.dispose();
  }

  Future<void> _runBulkReowner() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    final newOwner = _newOwnerController.text.trim();
    if (newOwner.isEmpty) {
      _showStaffSnack(context, 'Enter a new owner username or ID.');
      return;
    }
    setState(() => _busy = true);
    try {
      await _staffApi.bulkReowner(
        account: account,
        newOwner: newOwner,
        reownerVersions: _reownerVersions,
        postEvents: _postEvents,
        searchQuery: _searchController.text.trim().isEmpty
            ? null
            : _searchController.text.trim(),
      );
      if (!mounted) return;
      _showStaffSnack(context, 'Bulk reowner job submitted.');
    } catch (error) {
      if (mounted) {
        _showStaffSnack(
          context,
          _errorText(
            error,
            requiredRole: 'Staff+',
            isPreviewMode: widget.isPreviewMode,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runStuckDnp() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    final query = _dnpController.text.trim();
    if (query.isEmpty) {
      _showStaffSnack(context, 'Enter a tag query for Stuck DNP cleanup.');
      return;
    }
    setState(() => _busy = true);
    try {
      await _staffApi.stuckDnp(account: account, query: query);
      if (!mounted) return;
      _showStaffSnack(context, 'Stuck DNP cleanup submitted.');
    } catch (error) {
      if (mounted) {
        _showStaffSnack(
          context,
          _errorText(
            error,
            requiredRole: 'Staff+',
            isPreviewMode: widget.isPreviewMode,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isEmbedded = StaffEmbeddedPaneScope.isEmbeddedOf(context);

    return Scaffold(
      key: const ValueKey('staff_maintenance_tools_screen'),
      appBar: AppBar(
        automaticallyImplyLeading: !isEmbedded,
        title: const Text('Bulk Reowner & Stuck DNP'),
      ),
      body: ListingSignInGate(
        accountRepository: widget.accountRepository,
        sectionTitle: 'Bulk Reowner & Stuck DNP',
        description:
            'Sign in as Staff+ to reassign post uploaders or fix stuck DNP tags.',
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        signedInChild: ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.isPreviewMode) ...[
                      const ExpressiveBannerCard(
                        tone: ExpressiveBannerTone.info,
                        message:
                            'Staff Preview Mode is active. Running live bulk '
                            'maintenance jobs requires real Staff+ permissions.',
                      ),
                      const SizedBox(height: 12),
                    ],
                    Card(
                      key: const ValueKey('staff_bulk_reowner_card'),
                      elevation: 0,
                      margin: EdgeInsets.zero,
                      color: colors.surfaceContainerLow,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const AppSectionHeader(
                              icon: Icons.manage_accounts_rounded,
                              title: 'Bulk Reowner',
                              subtitle:
                                  'Reassign matching posts to another uploader',
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              key: const ValueKey('bulk_reowner_owner_field'),
                              controller: _newOwnerController,
                              decoration: const InputDecoration(
                                labelText: 'New owner username or ID',
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              key: const ValueKey('bulk_reowner_query_field'),
                              controller: _searchController,
                              decoration: const InputDecoration(
                                labelText: 'Post search query',
                              ),
                            ),
                            const SizedBox(height: 8),
                            CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              value: _reownerVersions,
                              title: const Text('Reowner post versions'),
                              onChanged: (v) => setState(
                                () => _reownerVersions = v ?? false,
                              ),
                            ),
                            CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              value: _postEvents,
                              title: const Text('Create post events'),
                              onChanged: (v) =>
                                  setState(() => _postEvents = v ?? false),
                            ),
                            const SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: FilledButton.tonalIcon(
                                key: const ValueKey(
                                  'bulk_reowner_submit_button',
                                ),
                                onPressed: _busy ? null : _runBulkReowner,
                                icon: const Icon(
                                  Icons.drive_file_move_outline,
                                  size: 18,
                                ),
                                label: const Text('Run Bulk Reowner'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Card(
                      key: const ValueKey('staff_stuck_dnp_card'),
                      elevation: 0,
                      margin: EdgeInsets.zero,
                      color: colors.surfaceContainerLow,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const AppSectionHeader(
                              icon: Icons.cleaning_services_rounded,
                              title: 'Stuck DNP Cleanup',
                              subtitle:
                                  'Recalculate stuck avoid_posting / conditional_dnp tags',
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              key: const ValueKey('stuck_dnp_query_field'),
                              controller: _dnpController,
                              decoration: const InputDecoration(
                                labelText: 'Tag query (e.g. artist_name)',
                              ),
                            ),
                            const SizedBox(height: 12),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: FilledButton.tonalIcon(
                                key: const ValueKey('stuck_dnp_submit_button'),
                                onPressed: _busy ? null : _runStuckDnp,
                                icon: const Icon(
                                  Icons.auto_fix_high_rounded,
                                  size: 18,
                                ),
                                label: const Text('Run Stuck DNP'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// 1AA. USER STAFF LOOKUP SCREEN (Moderator+)
// =============================================================================

class _UserStaffLookupScreen extends StatefulWidget {
  const _UserStaffLookupScreen({
    required this.accountRepository,
    required this.apiClient,
    required this.permissions,
    this.isPreviewMode = false,
    this.onOpenAccountSwitcher,
    this.onOpenUser,
    this.onOpenTagSearch,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final UserPermissions permissions;
  final bool isPreviewMode;
  final VoidCallback? onOpenAccountSwitcher;
  final void Function(String idOrName)? onOpenUser;
  final void Function(String query)? onOpenTagSearch;

  @override
  State<_UserStaffLookupScreen> createState() => _UserStaffLookupScreenState();
}

class _UserStaffLookupScreenState extends State<_UserStaffLookupScreen> {
  final _userIdController = TextEditingController();
  final _userNameController = TextEditingController();
  int? _inspectedUserId;
  String? _inspectedUserName;

  @override
  void dispose() {
    _userIdController.dispose();
    _userNameController.dispose();
    super.dispose();
  }

  void _submitLookup() {
    final parsedId = int.tryParse(_userIdController.text.trim());
    if (parsedId == null || parsedId <= 0) {
      _showStaffSnack(context, 'Enter a valid numeric User ID.');
      return;
    }
    final name = _userNameController.text.trim();
    setState(() {
      _inspectedUserId = parsedId;
      _inspectedUserName = name.isEmpty ? null : name;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isEmbedded = StaffEmbeddedPaneScope.isEmbeddedOf(context);
    final account = widget.accountRepository.activeAccount;

    return Scaffold(
      key: const ValueKey('staff_user_lookup_screen'),
      appBar: AppBar(
        automaticallyImplyLeading: !isEmbedded,
        title: const Text('User Staff Lookup'),
      ),
      body: ListingSignInGate(
        accountRepository: widget.accountRepository,
        sectionTitle: 'User Staff Lookup',
        description:
            'Sign in as Moderator+ to inspect alt correlation, spammer cleanup, '
            'and staff notes.',
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        signedInChild: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              child: Card(
                key: const ValueKey('staff_user_lookup_card'),
                elevation: 0,
                margin: EdgeInsets.zero,
                color: colors.surfaceContainerLow,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final isWideForm = constraints.maxWidth >= 560;
                      final idField = TextField(
                        key: const ValueKey('user_lookup_id_field'),
                        controller: _userIdController,
                        keyboardType: TextInputType.number,
                        textInputAction: TextInputAction.next,
                        onSubmitted: (_) => _submitLookup(),
                        decoration: const InputDecoration(
                          labelText: 'User ID (required)',
                        ),
                      );
                      final nameField = TextField(
                        key: const ValueKey('user_lookup_name_field'),
                        controller: _userNameController,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _submitLookup(),
                        decoration: const InputDecoration(
                          labelText: 'Username (optional)',
                        ),
                      );
                      final submitBtn = FilledButton.icon(
                        key: const ValueKey('user_lookup_submit_button'),
                        onPressed: _submitLookup,
                        icon: const Icon(Icons.person_search_rounded, size: 18),
                        label: const Text('Open Tools'),
                      );

                      if (isWideForm) {
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(child: idField),
                            const SizedBox(width: 12),
                            Expanded(child: nameField),
                            const SizedBox(width: 12),
                            submitBtn,
                          ],
                        );
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          idField,
                          const SizedBox(height: 12),
                          nameField,
                          const SizedBox(height: 12),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: submitBtn,
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
            Expanded(
              child:
                  (_inspectedUserId != null &&
                      account != null &&
                      !account.isAnonymous)
                  ? _UserStaffToolsSheetContent(
                      key: ValueKey(
                        'user_staff_tools_inline_$_inspectedUserId',
                      ),
                      account: account,
                      apiClient: widget.apiClient,
                      permissions: widget.permissions,
                      userId: _inspectedUserId!,
                      userName: _inspectedUserName,
                      embedded: true,
                      onClear: () => setState(() {
                        _inspectedUserId = null;
                        _inspectedUserName = null;
                      }),
                      onOpenUser: widget.onOpenUser,
                      onOpenTagSearch: widget.onOpenTagSearch,
                    )
                  : Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(24),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 420),
                          child: const ExpressiveEmptyState(
                            icon: Icons.person_search_rounded,
                            title: 'Inspect any user account',
                            subtitle:
                                'Enter a numeric User ID above to load alt '
                                'correlation, spammer cleanup, feedback, '
                                'upload controls, and staff notes.',
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// 1B. POST DISAPPROVALS LOG SCREEN (Approver / Janitor+)
// =============================================================================

/// Native colleague post disapprovals log (`GET /staff/post/disapprovals.json`)
/// with bottom search (Post ID or creator username), reason chips, and
/// swipeable pagination.
class PostDisapprovalsLogScreen extends StatefulWidget {
  const PostDisapprovalsLogScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.permissions,
    this.isPreviewMode = false,
    this.onOpenAccountSwitcher,
    this.onOpenPostId,
    this.onOpenUser,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final UserPermissions? permissions;
  final bool isPreviewMode;
  final VoidCallback? onOpenAccountSwitcher;
  final void Function(int postId)? onOpenPostId;
  final void Function(String idOrName)? onOpenUser;

  @override
  State<PostDisapprovalsLogScreen> createState() =>
      _PostDisapprovalsLogScreenState();
}

class _PostDisapprovalsLogScreenState extends State<PostDisapprovalsLogScreen> {
  CancelToken? _cancelToken;
  final _searchController = TextEditingController();
  String? _selectedReason;
  bool _onlyWithMessage = false;
  List<PostDisapprovalEntry> _entries = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;

  static const int _pageSize = 40;

  StaffModerationApi get _staffApi => StaffModerationApi(widget.apiClient);

  bool get _isPreview =>
      widget.isPreviewMode || _isPreviewPermissions(widget.permissions);

  @override
  void initState() {
    super.initState();
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _searchController.dispose();
    super.dispose();
  }

  void _handleAccountChanged() => _loadPage(1);

  Future<void> _loadPage(int page) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      if (mounted) {
        setState(() {
          _entries = const [];
          _isLoading = false;
          _error = null;
          _hasNextPage = false;
        });
      }
      return;
    }

    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    final rawQuery = _searchController.text.trim();
    final cleanedId = rawQuery.startsWith('#') ? rawQuery.substring(1) : rawQuery;
    final parsedPostId = int.tryParse(cleanedId);
    final creatorName =
        rawQuery.isNotEmpty && (parsedPostId == null || parsedPostId <= 0)
        ? rawQuery
        : null;

    try {
      final fetched = await _staffApi.fetchDisapprovals(
        account: account,
        postId: parsedPostId != null && parsedPostId > 0 ? parsedPostId : null,
        creatorName: creatorName,
        reason: _selectedReason,
        hasMessage: _onlyWithMessage ? true : null,
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _entries = fetched;
        _page = page;
        _hasNextPage = fetched.length >= _pageSize;
        _isLoading = false;
      });
    } on DioException catch (error) {
      if (CancelToken.isCancel(error) || !mounted) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Approver / Janitor+',
          isPreviewMode: _isPreview,
        );
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Approver / Janitor+',
          isPreviewMode: _isPreview,
        );
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
    );

    return Scaffold(
      key: const ValueKey('post_disapprovals_log_screen'),
      appBar: AppBar(
        automaticallyImplyLeading: !StaffEmbeddedPaneScope.isEmbeddedOf(
          context,
        ),
        title: const Text('Post Disapprovals'),
      ),
      body: ListingSignInGate(
        accountRepository: widget.accountRepository,
        sectionTitle: 'Post Disapprovals',
        description:
            'Sign in with Approver or Janitor+ permissions to browse post disapprovals.',
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        signedInChild: Column(
          children: [
            ListingTopFilterBar(
              child: ListingFilterChipStrip.chips(
                chips: [
                  for (final item in const <(String?, String)>[
                    (null, 'All'),
                    ('borderline_quality', 'Quality'),
                    ('borderline_relevancy', 'Relevancy'),
                    ('other', 'Other'),
                  ])
                    ChoiceChip(
                      key: ValueKey(
                        'disapprovals_reason_${item.$1 ?? 'all'}',
                      ),
                      label: Text(item.$2),
                      selected: _selectedReason == item.$1,
                      onSelected: (selected) {
                        if (!selected || _selectedReason == item.$1) return;
                        setState(() => _selectedReason = item.$1);
                        _loadPage(1);
                      },
                    ),
                  FilterChip(
                    key: const ValueKey('disapprovals_has_message_chip'),
                    label: const Text('With message'),
                    selected: _onlyWithMessage,
                    onSelected: (value) {
                      setState(() => _onlyWithMessage = value);
                      _loadPage(1);
                    },
                  ),
                ],
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  ListingStateBody(
                    isLoading: _isLoading,
                    isEmpty: _entries.isEmpty,
                    error: _error,
                    emptyLabel: 'No post disapprovals match these filters.',
                    onRetry: () => _loadPage(_page),
                    child: RefreshIndicator(
                      onRefresh: () => _loadPage(_page),
                      child: ListView.separated(
                        padding: EdgeInsets.fromLTRB(
                          12,
                          12,
                          12,
                          bottomClearance,
                        ),
                        itemCount: _entries.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final entry = _entries[index];
                          return Card(
                            key: ValueKey(
                              'post_disapproval_log_card_${entry.id}',
                            ),
                            elevation: 0,
                            color: colors.surfaceContainerLow,
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      ActionChip(
                                        key: ValueKey(
                                          'disapproval_post_chip_${entry.id}',
                                        ),
                                        avatar: const Icon(
                                          Icons.image_outlined,
                                          size: 16,
                                        ),
                                        label: Text('Post #${entry.postId}'),
                                        onPressed: widget.onOpenPostId != null &&
                                                entry.postId > 0
                                            ? () => widget.onOpenPostId!(
                                                  entry.postId,
                                                )
                                            : null,
                                      ),
                                      AppStatusPill(
                                        label: entry.reasonLabel,
                                        tone: AppStatusTone.error,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          minWidth: 44,
                                          minHeight: 44,
                                        ),
                                        child: InkWell(
                                          key: ValueKey(
                                            'disapproval_creator_${entry.id}',
                                          ),
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          onTap: widget.onOpenUser != null
                                              ? () => widget.onOpenUser!(
                                                    entry.creatorName ??
                                                        '${entry.userId}',
                                                  )
                                              : null,
                                          child: Center(
                                            widthFactor: 1,
                                            heightFactor: 1,
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 4,
                                                vertical: 8,
                                              ),
                                              child: Text(
                                                'By ${entry.displayCreator}',
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .labelMedium
                                                    ?.copyWith(
                                                      color: widget
                                                                  .onOpenUser !=
                                                              null
                                                          ? colors.primary
                                                          : colors
                                                              .onSurfaceVariant,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (entry.createdAt != null)
                                        Text(
                                          '• ${_formatStaffDate(entry.createdAt!)}',
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelSmall
                                              ?.copyWith(
                                                color: colors.onSurfaceVariant,
                                              ),
                                        ),
                                    ],
                                  ),
                                  if (entry.message != null &&
                                      entry.message!.trim().isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    Text(
                                      entry.message!.trim(),
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: ListingBottomSearchDock(
                      controller: _searchController,
                      searchBarKey: const ValueKey(
                        'post_disapprovals_search_field',
                      ),
                      hintText: 'Filter by Post ID or creator…',
                      onSubmitted: (_) => _loadPage(1),
                      pager: ListingPagerBar(
                        page: _page,
                        canGoPrevious: _page > 1 && !_isLoading,
                        canGoNext: _hasNextPage && !_isLoading,
                        isLoading: _isLoading,
                        onPrevious: () => _loadPage(_page - 1),
                        onNext: () => _loadPage(_page + 1),
                        onJumpToPage: _loadPage,
                      ),
                      trailingActions: [
                        IconButton(
                          tooltip: 'Refresh disapprovals',
                          onPressed: _isLoading ? null : () => _loadPage(_page),
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// 2. TICKET MODERATION SCREEN (Moderator+)
// =============================================================================

enum _TicketQueueFilter { unclaimed, myClaims, pending, resolved }

/// Moderator ticket triage queue featuring Unclaimed / My Claims / Pending /
/// Resolved filter chips, one-tap Claim/Unclaim, and a structured Resolve
/// dialog (`status`, `response`, `record_type`, `send_update_dmail`).
class TicketModerationScreen extends StatefulWidget {
  const TicketModerationScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.permissions,
    this.isPreviewMode = false,
    this.onOpenAccountSwitcher,
    this.onOpenPostId,
    this.onOpenUser,
    this.onOpenTagSearch,
    this.onOpenWiki,
    this.onOpenUrl,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final UserPermissions? permissions;
  final bool isPreviewMode;
  final VoidCallback? onOpenAccountSwitcher;
  final void Function(int postId)? onOpenPostId;
  final void Function(String idOrName)? onOpenUser;
  final void Function(String query)? onOpenTagSearch;
  final void Function(String title)? onOpenWiki;
  final Future<bool> Function(Uri uri)? onOpenUrl;

  @override
  State<TicketModerationScreen> createState() => _TicketModerationScreenState();
}

class _TicketModerationScreenState extends State<TicketModerationScreen> {
  CancelToken? _cancelToken;
  _TicketQueueFilter _filter = _TicketQueueFilter.unclaimed;
  String? _selectedQtype;
  List<TicketItem> _tickets = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;
  final Set<int> _mutatingIds = {};

  static const int _pageSize = 40;
  static const List<String> _allTargetTypes = <String>[
    ...kTicketTargetTypes,
    'replacement',
  ];

  TicketsNewsMascotsApi get _ticketsApi =>
      TicketsNewsMascotsApi(widget.apiClient);
  StaffModerationApi get _staffApi => StaffModerationApi(widget.apiClient);
  bool get _isPreview =>
      widget.isPreviewMode || _isPreviewPermissions(widget.permissions);

  @override
  void initState() {
    super.initState();
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    super.dispose();
  }

  void _handleAccountChanged() => _loadPage(1);

  Future<void> _loadPage(int page) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      if (mounted) {
        setState(() {
          _tickets = const [];
          _isLoading = false;
          _error = null;
          _hasNextPage = false;
        });
      }
      return;
    }

    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      String? statusParam;
      String? claimantParam;
      switch (_filter) {
        case _TicketQueueFilter.unclaimed:
          statusParam = 'pending_unclaimed';
        case _TicketQueueFilter.myClaims:
          claimantParam = account.username;
        case _TicketQueueFilter.pending:
          statusParam = 'pending';
        case _TicketQueueFilter.resolved:
          statusParam = null;
      }

      final fetched = await _ticketsApi.fetchTickets(
        account: account,
        status: statusParam,
        qtype: _selectedQtype,
        claimantName: claimantParam,
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;

      final filtered = switch (_filter) {
        _TicketQueueFilter.unclaimed =>
          fetched
              .where((t) => t.isPending && t.claimantId == null)
              .toList(growable: false),
        _TicketQueueFilter.myClaims =>
          widget.permissions?.userId != null
              ? fetched
                    .where((t) => t.claimantId == widget.permissions!.userId)
                    .toList(growable: false)
              : fetched.where((t) => t.claimantId != null).toList(growable: false),
        _TicketQueueFilter.pending =>
          fetched.where((t) => t.isPending).toList(growable: false),
        _TicketQueueFilter.resolved =>
          fetched
              .where((t) => t.isApproved || t.isPartial)
              .toList(growable: false),
      };

      setState(() {
        _tickets = filtered;
        _page = page;
        _hasNextPage = fetched.length >= _pageSize;
        _isLoading = false;
      });
    } on DioException catch (error) {
      if (CancelToken.isCancel(error) || !mounted) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Moderator+',
          isPreviewMode: _isPreview,
        );
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Moderator+',
          isPreviewMode: _isPreview,
        );
        _isLoading = false;
      });
    }
  }

  Future<void> _claimTicket(TicketItem ticket) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    setState(() => _mutatingIds.add(ticket.id));
    try {
      final updated = await _staffApi.claimTicket(
        account: account,
        ticketId: ticket.id,
      );
      if (!mounted) return;
      _showStaffSnack(context, 'Claimed ticket #${ticket.id}.');
      if (updated != null && _filter != _TicketQueueFilter.unclaimed) {
        setState(() {
          _tickets = [
            for (final item in _tickets)
              if (item.id == ticket.id) updated else item,
          ];
        });
      } else {
        await _loadPage(_page);
      }
    } catch (error) {
      if (mounted) _showStaffSnack(context, _errorText(error));
    } finally {
      if (mounted) setState(() => _mutatingIds.remove(ticket.id));
    }
  }

  Future<void> _unclaimTicket(TicketItem ticket) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    setState(() => _mutatingIds.add(ticket.id));
    try {
      await _staffApi.unclaimTicket(account: account, ticketId: ticket.id);
      if (!mounted) return;
      _showStaffSnack(context, 'Unclaimed ticket #${ticket.id}.');
      await _loadPage(_page);
    } catch (error) {
      if (mounted) _showStaffSnack(context, _errorText(error));
    } finally {
      if (mounted) setState(() => _mutatingIds.remove(ticket.id));
    }
  }

  Future<void> _openResolveDialog(TicketItem ticket) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    var selectedStatus =
        (ticket.status == 'approved' || ticket.status == 'partial')
        ? ticket.status
        : 'approved';
    String? selectedRecordType;
    var sendUpdateDmail = true;
    var isSubmitting = false;

    final resolved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => DialogControllerScope(
        initialTexts: [ticket.response],
        builder: (context, controllers, setDialogState) {
          final responseController = controllers[0];
          return ExpressiveDialog(
            icon: Icons.check_circle_outline_rounded,
            title: 'Resolve Ticket #${ticket.id}',
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Target: ${ticket.targetLabel}',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    key: const ValueKey('ticket_resolve_status_dropdown'),
                    initialValue: selectedStatus,
                    decoration: const InputDecoration(
                      labelText: 'Status',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'approved',
                        child: Text('Approved (Resolved)'),
                      ),
                      DropdownMenuItem(
                        value: 'partial',
                        child: Text('Partial'),
                      ),
                    ],
                    onChanged: isSubmitting
                        ? null
                        : (v) {
                            if (v != null) {
                              setDialogState(() => selectedStatus = v);
                            }
                          },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    key: const ValueKey('ticket_resolve_record_type_dropdown'),
                    initialValue: selectedRecordType,
                    decoration: const InputDecoration(
                      labelText: 'User Record / Warning (optional)',
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('None'),
                      ),
                      for (final type in kWarningRecordTypes)
                        DropdownMenuItem<String?>(
                          value: type,
                          child: Text(
                            '${type[0].toUpperCase()}${type.substring(1)}',
                          ),
                        ),
                    ],
                    onChanged: isSubmitting
                        ? null
                        : (v) => setDialogState(() => selectedRecordType = v),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('ticket_resolve_response_field'),
                    controller: responseController,
                    enabled: !isSubmitting,
                    minLines: 3,
                    maxLines: 6,
                    decoration: const InputDecoration(
                      labelText: 'Moderator response (DText)',
                      hintText: 'Explain the action taken…',
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    key: const ValueKey('ticket_resolve_send_dmail_switch'),
                    contentPadding: EdgeInsets.zero,
                    value: sendUpdateDmail,
                    title: const Text('Send update DMail'),
                    subtitle: const Text(
                      'Notify the reporter about this ticket resolution',
                    ),
                    onChanged: isSubmitting
                        ? null
                        : (v) => setDialogState(() => sendUpdateDmail = v),
                  ),
                ],
              ),
            ),
            actions: [
            TextButton(
              onPressed: isSubmitting
                  ? null
                  : () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const ValueKey('ticket_resolve_submit_button'),
              onPressed: isSubmitting
                  ? null
                  : () async {
                      final body = responseController.text.trim();
                      if (body.isEmpty) {
                        _showStaffSnack(
                          context,
                          'Please enter a response before saving.',
                        );
                        return;
                      }
                      setDialogState(() => isSubmitting = true);
                      try {
                        await _staffApi.updateTicket(
                          account: account,
                          ticketId: ticket.id,
                          response: body,
                          status: selectedStatus,
                          recordType: selectedRecordType,
                          sendUpdateDmail: sendUpdateDmail,
                        );
                        if (dialogContext.mounted) {
                          Navigator.of(dialogContext).pop(true);
                        }
                      } catch (error) {
                        if (context.mounted) {
                          _showStaffSnack(context, _errorText(error));
                        }
                        if (dialogContext.mounted) {
                          setDialogState(() => isSubmitting = false);
                        }
                      }
                    },
              child: isSubmitting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Save Resolution'),
            ),
          ],
        );
        },
      ),
    );

    if (resolved == true && mounted) {
      _showStaffSnack(context, 'Ticket #${ticket.id} updated.');
      await _loadPage(_page);
    }
  }

  Future<void> _openTypeFilterSheet() async {
    await showAdaptiveModalSheet<void>(
      context: context,
      bottomSheetHeightFactor: null,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          return SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ExpressiveHeaderBar(
                  icon: Icons.filter_list_rounded,
                  title: 'Filter by Target Type',
                ),
                const Divider(height: 1),
                Flexible(
                  child: SingleChildScrollView(
                    key: const ValueKey('ticket_mod_type_filter_sheet'),
                    padding: const EdgeInsets.all(16),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilterChip(
                          key: const ValueKey('ticket_mod_qtype_all'),
                          label: const Text('All types'),
                          selected: _selectedQtype == null,
                          onSelected: (_) {
                            setState(() => _selectedQtype = null);
                            setSheetState(() {});
                            _loadPage(1);
                            Navigator.of(sheetContext).pop();
                          },
                        ),
                        for (final qtype in _allTargetTypes)
                          FilterChip(
                            key: ValueKey('ticket_mod_qtype_$qtype'),
                            label: Text(TicketItem.ticketTypeLabel(qtype)),
                            selected: _selectedQtype == qtype,
                            onSelected: (_) {
                              setState(() => _selectedQtype = qtype);
                              setSheetState(() {});
                              _loadPage(1);
                              Navigator.of(sheetContext).pop();
                            },
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.accountRepository.activeAccount;
    final host = account?.host ?? 'https://e621.net';
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: false,
      hasTopRow: true,
    );
    final typeLabel = _selectedQtype == null
        ? 'Type: All ▾'
        : 'Type: ${TicketItem.ticketTypeLabel(_selectedQtype!)} ▾';

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !StaffEmbeddedPaneScope.isEmbeddedOf(
          context,
        ),
        title: const Text('Ticket Moderation'),
      ),
      body: ListingSignInGate(
        accountRepository: widget.accountRepository,
        sectionTitle: 'Ticket Moderation',
        description: 'Sign in as Moderator+ to triage and resolve tickets.',
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        signedInChild: Column(
          children: [
            ListingTopFilterBar(
              child: ListingFilterChipStrip.chips(
                chips: [
                  _queueChip(
                    key: const ValueKey('ticket_filter_unclaimed'),
                    label: 'Unclaimed',
                    filter: _TicketQueueFilter.unclaimed,
                  ),
                  _queueChip(
                    key: const ValueKey('ticket_filter_my_claims'),
                    label: 'My Claims',
                    filter: _TicketQueueFilter.myClaims,
                  ),
                  _queueChip(
                    key: const ValueKey('ticket_filter_pending'),
                    label: 'Pending',
                    filter: _TicketQueueFilter.pending,
                  ),
                  _queueChip(
                    key: const ValueKey('ticket_filter_resolved'),
                    label: 'Resolved',
                    filter: _TicketQueueFilter.resolved,
                  ),
                  FilterChip(
                    key: const ValueKey('ticket_qtype_selector'),
                    label: Text(typeLabel),
                    selected: _selectedQtype != null,
                    showCheckmark: false,
                    onSelected: (_) => _openTypeFilterSheet(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  ListingStateBody(
                    isLoading: _isLoading,
                    isEmpty: _tickets.isEmpty,
                    error: _error,
                    emptyLabel: 'No tickets match this filter.',
                    onRetry: () => _loadPage(_page),
                    child: RefreshIndicator(
                      onRefresh: () => _loadPage(_page),
                      child: ListView.separated(
                        padding: EdgeInsets.fromLTRB(
                          12,
                          12,
                          12,
                          bottomClearance,
                        ),
                        itemCount: _tickets.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) =>
                            _buildTicketCard(context, _tickets[index], host),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: ListingFloatingBottomActions(
                      pager: ListingPagerBar(
                        page: _page,
                        canGoPrevious: _page > 1 && !_isLoading,
                        canGoNext: _hasNextPage && !_isLoading,
                        isLoading: _isLoading,
                        onPrevious: () => _loadPage(_page - 1),
                        onNext: () => _loadPage(_page + 1),
                        onJumpToPage: _loadPage,
                      ),
                      actions: [
                        IconButton(
                          tooltip: 'Refresh tickets',
                          onPressed: _isLoading ? null : () => _loadPage(_page),
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _queueChip({
    required Key key,
    required String label,
    required _TicketQueueFilter filter,
  }) {
    return ChoiceChip(
      key: key,
      label: Text(label),
      selected: _filter == filter,
      onSelected: (selected) {
        if (!selected || _filter == filter) return;
        setState(() => _filter = filter);
        _loadPage(1);
      },
    );
  }

  Widget _buildTicketCard(
    BuildContext context,
    TicketItem ticket,
    String host,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final busy = _mutatingIds.contains(ticket.id);
    final isClaimed = ticket.claimantId != null && ticket.claimantId! > 0;
    final statusTone = ticket.isApproved
        ? AppStatusTone.primary
        : ticket.isPartial
        ? AppStatusTone.tertiary
        : AppStatusTone.secondary;

    final VoidCallback? onTapTarget = () {
      if (ticket.dispId <= 0) return null;
      final qtype = ticket.qtype.trim().toLowerCase();
      if (qtype == 'post' && widget.onOpenPostId != null) {
        return () => widget.onOpenPostId!(ticket.dispId);
      }
      if (qtype == 'user' && widget.onOpenUser != null) {
        return () => widget.onOpenUser!('${ticket.dispId}');
      }
      if (qtype == 'wiki' && widget.onOpenWiki != null) {
        return () => widget.onOpenWiki!('${ticket.dispId}');
      }
      if ((qtype == 'pool' || qtype == 'set') &&
          widget.onOpenTagSearch != null) {
        return () => widget.onOpenTagSearch!('$qtype:${ticket.dispId}');
      }
      return null;
    }();
    final reporterTarget =
        ticket.creatorName != null && ticket.creatorName!.trim().isNotEmpty
        ? ticket.creatorName!.trim()
        : (ticket.creatorId > 0 ? '${ticket.creatorId}' : null);

    return Card(
      key: ValueKey('ticket_mod_card_${ticket.id}'),
      elevation: 0,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'Ticket #${ticket.id}',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (onTapTarget != null)
                  ActionChip(
                    key: ValueKey('ticket_mod_target_${ticket.id}'),
                    label: Text(ticket.targetLabel),
                    onPressed: onTapTarget,
                  )
                else
                  AppStatusPill(
                    label: ticket.targetLabel,
                    tone: AppStatusTone.neutral,
                  ),
                AppStatusPill(
                  label: ticket.status.toUpperCase(),
                  tone: statusTone,
                ),
                if (isClaimed && widget.onOpenUser != null)
                  ActionChip(
                    key: ValueKey('ticket_mod_claimant_${ticket.id}'),
                    avatar: const Icon(
                      Icons.assignment_ind_outlined,
                      size: 16,
                    ),
                    label: Text('Claimed (#${ticket.claimantId})'),
                    onPressed: () => widget.onOpenUser!('${ticket.claimantId}'),
                  )
                else
                  AppStatusPill(
                    label: isClaimed
                        ? 'Claimed (#${ticket.claimantId})'
                        : 'Unclaimed',
                    tone: isClaimed
                        ? AppStatusTone.tertiary
                        : AppStatusTone.error,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (reporterTarget != null && widget.onOpenUser != null)
                  InkWell(
                    key: ValueKey('ticket_mod_reporter_${ticket.id}'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => widget.onOpenUser!(reporterTarget),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: 44,
                        minHeight: 44,
                      ),
                      child: Center(
                        widthFactor: 1,
                        heightFactor: 1,
                        child: Text(
                          'Reporter: ${ticket.creatorName ?? 'User #${ticket.creatorId}'}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  Text(
                    'Reporter: ${ticket.creatorName ?? 'User #${ticket.creatorId}'}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                if (ticket.accusedId != null)
                  if (widget.onOpenUser != null)
                    InkWell(
                      key: ValueKey('ticket_mod_accused_${ticket.id}'),
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => widget.onOpenUser!('${ticket.accusedId}'),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minWidth: 44,
                          minHeight: 44,
                        ),
                        child: Center(
                          widthFactor: 1,
                          heightFactor: 1,
                          child: Text(
                            'Accused #${ticket.accusedId}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    )
                  else
                    Text(
                      'Accused #${ticket.accusedId}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                if (ticket.createdAt != null)
                  Text(
                    _formatStaffDate(ticket.createdAt!),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            if (ticket.reason.trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              DTextView(
                text: ticket.reason,
                baseHost: host,
                onOpenPostId: widget.onOpenPostId,
                onOpenTagSearch: widget.onOpenTagSearch,
                onOpenWiki: widget.onOpenWiki,
                onOpenUrl: widget.onOpenUrl,
              ),
            ],
            if (ticket.hasResponse) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Response',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.primary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    DTextView(
                      text: ticket.response,
                      baseHost: host,
                      onOpenPostId: widget.onOpenPostId,
                      onOpenTagSearch: widget.onOpenTagSearch,
                      onOpenWiki: widget.onOpenWiki,
                      onOpenUrl: widget.onOpenUrl,
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (!isClaimed)
                  FilledButton.tonalIcon(
                    key: ValueKey('ticket_claim_button_${ticket.id}'),
                    onPressed: busy ? null : () => _claimTicket(ticket),
                    icon: const Icon(Icons.pan_tool_alt_rounded, size: 18),
                    label: const Text('Claim'),
                  )
                else
                  OutlinedButton.icon(
                    key: ValueKey('ticket_unclaim_button_${ticket.id}'),
                    onPressed: busy ? null : () => _unclaimTicket(ticket),
                    icon: const Icon(Icons.undo_rounded, size: 18),
                    label: const Text('Unclaim'),
                  ),
                FilledButton.icon(
                  key: ValueKey('ticket_resolve_button_${ticket.id}'),
                  onPressed: busy ? null : () => _openResolveDialog(ticket),
                  icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
                  label: const Text('Resolve'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// 3. EDIT HISTORIES SCREEN (Moderator+)
// =============================================================================

/// Moderator revision audit view for Blips, Comments, and ForumPosts with
/// creator filtering and inline visual diff cards.
class EditHistoriesScreen extends StatefulWidget {
  const EditHistoriesScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.isPreviewMode = false,
    this.onOpenAccountSwitcher,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final bool isPreviewMode;
  final VoidCallback? onOpenAccountSwitcher;

  @override
  State<EditHistoriesScreen> createState() => _EditHistoriesScreenState();
}

class _EditHistoriesScreenState extends State<EditHistoriesScreen> {
  CancelToken? _cancelToken;
  String? _selectedType; // null = All, or Blip / Comment / ForumPost
  final _editorController = TextEditingController();
  final _bodyController = TextEditingController();
  List<EditHistoryEntry> _entries = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;

  static const int _pageSize = 40;

  StaffModerationApi get _staffApi => StaffModerationApi(widget.apiClient);

  @override
  void initState() {
    super.initState();
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _editorController.dispose();
    _bodyController.dispose();
    super.dispose();
  }

  void _handleAccountChanged() => _loadPage(1);

  Future<void> _loadPage(int page) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) {
      if (mounted) {
        setState(() {
          _entries = const [];
          _isLoading = false;
          _error = null;
          _hasNextPage = false;
        });
      }
      return;
    }

    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final fetched = await _staffApi.fetchEditHistories(
        account: account,
        versionableType: _selectedType,
        editorName: _editorController.text.trim().isEmpty
            ? null
            : _editorController.text.trim(),
        bodyMatches: _bodyController.text.trim().isEmpty
            ? null
            : _bodyController.text.trim(),
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _entries = fetched;
        _page = page;
        _hasNextPage = fetched.length >= _pageSize;
        _isLoading = false;
      });
    } on DioException catch (error) {
      if (CancelToken.isCancel(error) || !mounted) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Moderator+',
          isPreviewMode: widget.isPreviewMode,
        );
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Moderator+',
          isPreviewMode: widget.isPreviewMode,
        );
        _isLoading = false;
      });
    }
  }

  Future<void> _openCreatorFilterSheet() async {
    final result = await showAdaptiveModalSheet<String>(
      context: context,
      bottomSheetHeightFactor: null,
      builder: (sheetContext) => DialogControllerScope(
        initialTexts: [_editorController.text],
        builder: (context, controllers, _) {
          final ctrl = controllers[0];
          return SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ExpressiveHeaderBar(
                  icon: Icons.person_search_rounded,
                  title: 'Filter by Creator / Editor',
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        key: const ValueKey('edit_history_editor_field'),
                        controller: ctrl,
                        autofocus: true,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (v) => Navigator.of(sheetContext).pop(v),
                        decoration: const InputDecoration(
                          labelText: 'Creator / Editor username',
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: () => Navigator.of(sheetContext).pop(''),
                            child: const Text('Clear'),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            key: const ValueKey('edit_history_apply_filter'),
                            onPressed: () =>
                                Navigator.of(sheetContext).pop(ctrl.text),
                            child: const Text('Apply'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (result == null || !mounted) return;
    setState(() => _editorController.text = result.trim());
    await _loadPage(1);
  }

  EditHistoryEntry? _findPreviousRevision(EditHistoryEntry entry) {
    EditHistoryEntry? best;
    for (final candidate in _entries) {
      if (candidate.versionableType == entry.versionableType &&
          candidate.versionableId == entry.versionableId &&
          candidate.version < entry.version) {
        if (best == null || candidate.version > best.version) {
          best = candidate;
        }
      }
    }
    return best;
  }

  Future<void> _openFullHistorySheet(EditHistoryEntry entry) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    await showAdaptiveModalSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Column(
          children: [
            ExpressiveHeaderBar(
              icon: Icons.history_rounded,
              title: '${entry.versionableType} #${entry.versionableId}',
              subtitle: 'Full revision history',
              trailing: [
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(sheetContext).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const Divider(height: 1),
            Expanded(
              child: FutureBuilder<List<EditHistoryEntry>>(
                future: _staffApi.fetchEditHistoryById(
                  account: account,
                  id: entry.versionableId,
                  type: entry.versionableType,
                ),
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _errorText(
                            snapshot.error!,
                            requiredRole: 'Moderator+',
                            isPreviewMode: widget.isPreviewMode,
                          ),
                        ),
                      ),
                    );
                  }
                  final revisions = List<EditHistoryEntry>.from(
                    snapshot.data ?? const [],
                  )..sort((a, b) => b.version.compareTo(a.version));
                  if (revisions.isEmpty) {
                    return const Center(child: Text('No revisions found.'));
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    itemCount: revisions.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final rev = revisions[index];
                      final prev = index + 1 < revisions.length
                          ? revisions[index + 1]
                          : null;
                      return _InlineDiffCard(
                        entry: rev,
                        previousEntry: prev,
                        showCompareButton: false,
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
    );
    final activeEditor = _editorController.text.trim();

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !StaffEmbeddedPaneScope.isEmbeddedOf(
          context,
        ),
        title: const Text('Edit Histories'),
      ),
      body: ListingSignInGate(
        accountRepository: widget.accountRepository,
        sectionTitle: 'Edit Histories',
        description:
            'Sign in as Moderator+ to inspect Blip, Comment, and ForumPost '
            'revision histories.',
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        signedInChild: Column(
          children: [
            ListingTopFilterBar(
              child: ListingFilterChipStrip.chips(
                chips: [
                  ChoiceChip(
                    key: const ValueKey('edit_history_type_all'),
                    label: const Text('All'),
                    selected: _selectedType == null,
                    onSelected: (selected) {
                      if (!selected || _selectedType == null) return;
                      setState(() => _selectedType = null);
                      _loadPage(1);
                    },
                  ),
                  for (final type in const ['Blip', 'Comment', 'ForumPost'])
                    ChoiceChip(
                      key: ValueKey('edit_history_type_$type'),
                      label: Text(type),
                      selected: _selectedType == type,
                      onSelected: (selected) {
                        if (!selected || _selectedType == type) return;
                        setState(() => _selectedType = type);
                        _loadPage(1);
                      },
                    ),
                  if (activeEditor.isNotEmpty)
                    InputChip(
                      key: const ValueKey('edit_history_active_editor_chip'),
                      label: Text('Editor: $activeEditor'),
                      onPressed: _openCreatorFilterSheet,
                      onDeleted: () {
                        setState(() => _editorController.clear());
                        _loadPage(1);
                      },
                    ),
                ],
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  ListingStateBody(
                    isLoading: _isLoading,
                    isEmpty: _entries.isEmpty,
                    error: _error,
                    emptyLabel: 'No edit history revisions found.',
                    onRetry: () => _loadPage(_page),
                    child: RefreshIndicator(
                      onRefresh: () => _loadPage(_page),
                      child: ListView.separated(
                        padding: EdgeInsets.fromLTRB(
                          12,
                          12,
                          12,
                          bottomClearance,
                        ),
                        itemCount: _entries.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final entry = _entries[index];
                          return _InlineDiffCard(
                            entry: entry,
                            previousEntry: _findPreviousRevision(entry),
                            onCompareAll: () => _openFullHistorySheet(entry),
                          );
                        },
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: ListingBottomSearchDock(
                      controller: _bodyController,
                      searchBarKey: const ValueKey('edit_history_body_field'),
                      hintText: 'Search revision body…',
                      onSubmitted: (_) => _loadPage(1),
                      pager: ListingPagerBar(
                        page: _page,
                        canGoPrevious: _page > 1 && !_isLoading,
                        canGoNext: _hasNextPage && !_isLoading,
                        isLoading: _isLoading,
                        onPrevious: () => _loadPage(_page - 1),
                        onNext: () => _loadPage(_page + 1),
                        onJumpToPage: _loadPage,
                      ),
                      trailingActions: [
                        IconButton(
                          key: const ValueKey(
                            'edit_history_editor_filter_button',
                          ),
                          tooltip: activeEditor.isEmpty
                              ? 'Filter by creator / editor'
                              : 'Editor: $activeEditor',
                          onPressed: _openCreatorFilterSheet,
                          icon: Icon(
                            activeEditor.isEmpty
                                ? Icons.person_search_outlined
                                : Icons.person_search_rounded,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Refresh edit histories',
                          onPressed: _isLoading ? null : () => _loadPage(_page),
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// 4. VOTE AUDIT MODERATION SCREEN (Moderator+ / Admin+)
// =============================================================================

/// Dual-tab Post Votes & Comment Votes audit console featuring a
/// `duplicates_only` toggle, multi-select checkboxes, batch **Lock** (Mod+),
/// and batch **Delete** (Admin+).
class VoteAuditModerationScreen extends StatefulWidget {
  const VoteAuditModerationScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    required this.permissions,
    this.isPreviewMode = false,
    this.onOpenAccountSwitcher,
    this.onOpenPostId,
    this.onOpenUser,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final UserPermissions permissions;
  final bool isPreviewMode;
  final VoidCallback? onOpenAccountSwitcher;
  final void Function(int postId)? onOpenPostId;
  final void Function(String idOrName)? onOpenUser;

  @override
  State<VoteAuditModerationScreen> createState() =>
      _VoteAuditModerationScreenState();
}

class _VoteAuditModerationScreenState extends State<VoteAuditModerationScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  int _activeTabIndex = 0;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this)
      ..addListener(_onTabChanged);
  }

  void _onTabChanged() {
    if (!mounted) return;
    if (_tabController.indexIsChanging) {
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    }
    if (_tabController.index != _activeTabIndex) {
      setState(() => _activeTabIndex = _tabController.index);
    }
  }

  void _selectTab(int index) {
    if (_activeTabIndex != index) {
      setState(() => _activeTabIndex = index);
    }
    _tabController.animateTo(index);
  }

  @override
  void dispose() {
    _tabController
      ..removeListener(_onTabChanged)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isPreview =
        widget.isPreviewMode || _isPreviewPermissions(widget.permissions);
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !StaffEmbeddedPaneScope.isEmbeddedOf(
          context,
        ),
        title: const Text('Vote Audit & Locks'),
      ),
      body: ListingSignInGate(
        accountRepository: widget.accountRepository,
        sectionTitle: 'Vote Audit',
        description:
            'Sign in as Moderator+ to inspect post and comment votes.',
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        signedInChild: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppSegmentedPillBar<int>(
              key: const ValueKey('vote_audit_segmented_bar'),
              selectedValue: _activeTabIndex,
              onSelected: _selectTab,
              options: const [
                AppSegmentedPillOption(
                  value: 0,
                  optionKey: ValueKey('vote_audit_tab_posts'),
                  icon: Icons.image_outlined,
                  label: 'Post Votes',
                ),
                AppSegmentedPillOption(
                  value: 1,
                  optionKey: ValueKey('vote_audit_tab_comments'),
                  icon: Icons.comment_outlined,
                  label: 'Comment Votes',
                ),
              ],
            ),
            Expanded(
              child: TabBarView(
                controller: _tabController,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  _VoteAuditTab(
                    isPostVotes: true,
                    accountRepository: widget.accountRepository,
                    apiClient: widget.apiClient,
                    permissions: widget.permissions,
                    isPreviewMode: isPreview,
                    onOpenPostId: widget.onOpenPostId,
                    onOpenUser: widget.onOpenUser,
                  ),
                  _VoteAuditTab(
                    isPostVotes: false,
                    accountRepository: widget.accountRepository,
                    apiClient: widget.apiClient,
                    permissions: widget.permissions,
                    isPreviewMode: isPreview,
                    onOpenUser: widget.onOpenUser,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VoteAuditRowData {
  const _VoteAuditRowData({
    required this.id,
    required this.targetId,
    required this.userId,
    this.userName,
    required this.score,
    required this.isLocked,
    this.createdAt,
  });

  final int id;
  final int targetId;
  final int userId;
  final String? userName;
  final int score;
  final bool isLocked;
  final DateTime? createdAt;
}

class _VoteAuditTab extends StatefulWidget {
  const _VoteAuditTab({
    required this.isPostVotes,
    required this.accountRepository,
    required this.apiClient,
    required this.permissions,
    this.isPreviewMode = false,
    this.onOpenPostId,
    this.onOpenUser,
  });

  final bool isPostVotes;
  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final UserPermissions permissions;
  final bool isPreviewMode;
  final void Function(int postId)? onOpenPostId;
  final void Function(String idOrName)? onOpenUser;

  @override
  State<_VoteAuditTab> createState() => _VoteAuditTabState();
}

class _VoteAuditTabState extends State<_VoteAuditTab>
    with AutomaticKeepAliveClientMixin {
  CancelToken? _cancelToken;
  final _searchController = TextEditingController();
  final _targetIdController = TextEditingController();
  final _userNameController = TextEditingController();
  bool _duplicatesOnly = false;
  int? _scoreFilter;
  List<_VoteAuditRowData> _rows = const [];
  final Set<int> _selectedIds = {};
  bool _isLoading = true;
  bool _isMutating = false;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;

  static const int _pageSize = 40;

  StaffModerationApi get _staffApi => StaffModerationApi(widget.apiClient);

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _searchController.dispose();
    _targetIdController.dispose();
    _userNameController.dispose();
    super.dispose();
  }

  void _handleAccountChanged() => _loadPage(1);

  void _applySmartSearch(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      _targetIdController.clear();
      _userNameController.clear();
    } else {
      final cleanedId = trimmed.startsWith('#') ? trimmed.substring(1) : trimmed;
      final parsedId = int.tryParse(cleanedId);
      if (parsedId != null && parsedId > 0) {
        _targetIdController.text = '$parsedId';
        _userNameController.clear();
      } else {
        _userNameController.text = trimmed;
        _targetIdController.clear();
      }
    }
    _loadPage(1);
  }

  Future<void> _openFilterSheet() async {
    final kindKey = widget.isPostVotes ? 'post' : 'comment';
    final result = await showAdaptiveModalSheet<({String targetId, String user})>(
      context: context,
      bottomSheetHeightFactor: null,
      builder: (sheetContext) => DialogControllerScope(
        initialTexts: [_targetIdController.text, _userNameController.text],
        builder: (context, controllers, _) {
          final targetCtrl = controllers[0];
          final userCtrl = controllers[1];
          return SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ExpressiveHeaderBar(
                  icon: Icons.tune_rounded,
                  title: widget.isPostVotes
                      ? 'Filter Post Votes'
                      : 'Filter Comment Votes',
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        key: ValueKey('vote_audit_${kindKey}_target_field'),
                        controller: targetCtrl,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: widget.isPostVotes
                              ? 'Post ID'
                              : 'Comment ID',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        key: ValueKey('vote_audit_${kindKey}_user_field'),
                        controller: userCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Voter username',
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: () => Navigator.of(
                              sheetContext,
                            ).pop((targetId: '', user: '')),
                            child: const Text('Clear'),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: () => Navigator.of(sheetContext).pop((
                              targetId: targetCtrl.text.trim(),
                              user: userCtrl.text.trim(),
                            )),
                            child: const Text('Apply'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _targetIdController.text = result.targetId;
      _userNameController.text = result.user;
      _searchController.text = result.user.isNotEmpty
          ? result.user
          : result.targetId;
    });
    await _loadPage(1);
  }

  Future<void> _loadPage(int page) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
      _selectedIds.clear();
    });

    final parsedTargetId = int.tryParse(_targetIdController.text.trim());
    final userName = _userNameController.text.trim().isEmpty
        ? null
        : _userNameController.text.trim();

    try {
      final List<_VoteAuditRowData> loaded;
      if (widget.isPostVotes) {
        final votes = await _staffApi.fetchPostVotes(
          account: account,
          postId: parsedTargetId,
          userName: userName,
          score: _scoreFilter,
          duplicatesOnly: _duplicatesOnly ? true : null,
          page: page,
          limit: _pageSize,
          cancelToken: token,
        );
        loaded = [
          for (final v in votes)
            _VoteAuditRowData(
              id: v.id,
              targetId: v.postId,
              userId: v.userId,
              userName: v.userName,
              score: v.score,
              isLocked: v.isLocked,
              createdAt: v.createdAt,
            ),
        ];
      } else {
        final votes = await _staffApi.fetchCommentVotes(
          account: account,
          commentId: parsedTargetId,
          userName: userName,
          score: _scoreFilter,
          duplicatesOnly: _duplicatesOnly ? true : null,
          page: page,
          limit: _pageSize,
          cancelToken: token,
        );
        loaded = [
          for (final v in votes)
            _VoteAuditRowData(
              id: v.id,
              targetId: v.commentId,
              userId: v.userId,
              userName: v.userName,
              score: v.score,
              isLocked: v.isLocked,
              createdAt: v.createdAt,
            ),
        ];
      }
      if (!mounted || token.isCancelled) return;
      setState(() {
        _rows = loaded;
        _page = page;
        _hasNextPage = loaded.length >= _pageSize;
        _isLoading = false;
      });
    } on DioException catch (error) {
      if (CancelToken.isCancel(error) || !mounted) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Moderator+',
          isPreviewMode: widget.isPreviewMode,
        );
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Moderator+',
          isPreviewMode: widget.isPreviewMode,
        );
        _isLoading = false;
      });
    }
  }

  Future<void> _batchLock() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || _selectedIds.isEmpty) return;
    final ids = _selectedIds.toList(growable: false);
    setState(() => _isMutating = true);
    try {
      if (widget.isPostVotes) {
        await _staffApi.lockPostVotes(account: account, ids: ids);
      } else {
        await _staffApi.lockCommentVotes(account: account, ids: ids);
      }
      if (!mounted) return;
      _showStaffSnack(context, 'Locked ${ids.length} vote(s).');
      await _loadPage(_page);
    } catch (error) {
      if (mounted) {
        _showStaffSnack(
          context,
          _errorText(
            error,
            requiredRole: 'Moderator+',
            isPreviewMode: widget.isPreviewMode,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isMutating = false);
    }
  }

  Future<void> _batchDelete() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || _selectedIds.isEmpty) return;
    final ids = _selectedIds.toList(growable: false);
    final confirmed = await _confirmStaffAction(
      context,
      title: 'Delete ${ids.length} vote(s)?',
      message:
          'Permanently deletes the selected vote records and recalculates '
          'scores. This action cannot be undone.',
      confirmLabel: 'Delete',
      isDestructive: true,
    );
    if (!confirmed || !mounted) return;

    setState(() => _isMutating = true);
    try {
      if (widget.isPostVotes) {
        await _staffApi.deletePostVotes(account: account, ids: ids);
      } else {
        await _staffApi.deleteCommentVotes(account: account, ids: ids);
      }
      if (!mounted) return;
      _showStaffSnack(context, 'Deleted ${ids.length} vote(s).');
      await _loadPage(_page);
    } catch (error) {
      if (mounted) {
        _showStaffSnack(
          context,
          _errorText(
            error,
            requiredRole: 'Admin',
            isPreviewMode: widget.isPreviewMode,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isMutating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colors = Theme.of(context).colorScheme;
    final kindKey = widget.isPostVotes ? 'post' : 'comment';
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
    );

    final batchBar = _selectedIds.isEmpty
        ? null
        : Material(
            color: colors.secondaryContainer,
            elevation: 2,
            borderRadius: BorderRadius.circular(28),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text(
                      '${_selectedIds.length} selected',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: colors.onSecondaryContainer,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        TextButton(
                          onPressed: _isMutating
                              ? null
                              : () => setState(() => _selectedIds.clear()),
                          child: const Text('Clear'),
                        ),
                        if (widget.permissions.isModeratorPlus)
                          FilledButton.tonalIcon(
                            key: ValueKey('vote_audit_${kindKey}_lock_button'),
                            onPressed: _isMutating ? null : _batchLock,
                            icon: const Icon(Icons.lock_rounded, size: 18),
                            label: const Text('Lock'),
                          ),
                        if (widget.permissions.isAdmin)
                          FilledButton.icon(
                            key: ValueKey('vote_audit_${kindKey}_delete_button'),
                            style: FilledButton.styleFrom(
                              backgroundColor: colors.error,
                              foregroundColor: colors.onError,
                            ),
                            onPressed: _isMutating ? null : _batchDelete,
                            icon: const Icon(
                              Icons.delete_forever_rounded,
                              size: 18,
                            ),
                            label: const Text('Delete'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );

    return Column(
      children: [
        ListingTopFilterBar(
          child: ListingFilterChipStrip.chips(
            chips: [
              FilterChip(
                key: ValueKey('vote_audit_${kindKey}_duplicates_toggle'),
                label: const Text('Duplicates only'),
                selected: _duplicatesOnly,
                onSelected: (selected) {
                  setState(() => _duplicatesOnly = selected);
                  _loadPage(1);
                },
              ),
              ChoiceChip(
                label: const Text('Any score'),
                selected: _scoreFilter == null,
                onSelected: (_) {
                  setState(() => _scoreFilter = null);
                  _loadPage(1);
                },
              ),
              ChoiceChip(
                label: const Text('Upvote (+1)'),
                selected: _scoreFilter == 1,
                onSelected: (_) {
                  setState(() => _scoreFilter = 1);
                  _loadPage(1);
                },
              ),
              ChoiceChip(
                label: const Text('Downvote (-1)'),
                selected: _scoreFilter == -1,
                onSelected: (_) {
                  setState(() => _scoreFilter = -1);
                  _loadPage(1);
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: Stack(
            children: [
              ListingStateBody(
                isLoading: _isLoading,
                isEmpty: _rows.isEmpty,
                error: _error,
                emptyLabel: widget.isPostVotes
                    ? 'No post votes match these filters.'
                    : 'No comment votes match these filters.',
                onRetry: () => _loadPage(_page),
                child: RefreshIndicator(
                  onRefresh: () => _loadPage(_page),
                  child: ListView.separated(
                    padding: EdgeInsets.fromLTRB(12, 12, 12, bottomClearance),
                    itemCount: _rows.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final row = _rows[index];
                      final checked = _selectedIds.contains(row.id);
                      final isPositive = row.score > 0;
                      final canOpenPost =
                          widget.isPostVotes && widget.onOpenPostId != null;
                      return Card(
                        elevation: 0,
                        color: checked
                            ? colors.secondaryContainer.withValues(alpha: 0.45)
                            : colors.surfaceContainerLow,
                        child: CheckboxListTile(
                          key: ValueKey(
                            'vote_audit_${kindKey}_check_${row.id}',
                          ),
                          value: checked,
                          onChanged: (value) {
                            setState(() {
                              if (value == true) {
                                _selectedIds.add(row.id);
                              } else {
                                _selectedIds.remove(row.id);
                              }
                            });
                          },
                          title: Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (canOpenPost)
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minWidth: 44,
                                    minHeight: 44,
                                  ),
                                  child: InkWell(
                                    key: ValueKey(
                                      'vote_audit_open_post_${row.id}',
                                    ),
                                    borderRadius: BorderRadius.circular(12),
                                    onTap: () =>
                                        widget.onOpenPostId!(row.targetId),
                                    child: Center(
                                      widthFactor: 1,
                                      heightFactor: 1,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 4,
                                          vertical: 8,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              'Post #${row.targetId}',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodyLarge
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w700,
                                                    color: colors.primary,
                                                  ),
                                            ),
                                            const SizedBox(width: 4),
                                            Icon(
                                              Icons.open_in_new_rounded,
                                              size: 16,
                                              color: colors.primary,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              else
                                Text(
                                  widget.isPostVotes
                                      ? 'Post #${row.targetId}'
                                      : 'Comment #${row.targetId}',
                                  style: Theme.of(context).textTheme.bodyLarge
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                              AppStatusPill(
                                label: isPositive
                                    ? '+${row.score}'
                                    : '${row.score}',
                                tone: isPositive
                                    ? AppStatusTone.primary
                                    : AppStatusTone.error,
                              ),
                              if (row.isLocked)
                                const AppStatusPill(
                                  label: 'LOCKED',
                                  tone: AppStatusTone.tertiary,
                                ),
                            ],
                          ),
                          subtitle: widget.onOpenUser != null &&
                                  (row.userName?.trim().isNotEmpty == true ||
                                      row.userId > 0)
                              ? Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    InkWell(
                                      key: ValueKey(
                                        'vote_audit_voter_${row.id}',
                                      ),
                                      borderRadius: BorderRadius.circular(12),
                                      onTap: () => widget.onOpenUser!(
                                        row.userName?.trim().isNotEmpty == true
                                            ? row.userName!.trim()
                                            : '${row.userId}',
                                      ),
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          minWidth: 44,
                                          minHeight: 44,
                                        ),
                                        child: Center(
                                          widthFactor: 1,
                                          heightFactor: 1,
                                          child: Text(
                                            'Voter: ${row.userName ?? 'User #${row.userId}'}',
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall
                                                ?.copyWith(
                                                  color: colors.primary,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    Text(
                                      '(Vote #${row.id})'
                                      '${row.createdAt != null ? ' • ${_formatStaffDate(row.createdAt!)}' : ''}',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: colors.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                )
                              : Text(
                                  'Voter: ${row.userName ?? 'User #${row.userId}'} '
                                  '(Vote #${row.id})'
                                  '${row.createdAt != null ? ' • ${_formatStaffDate(row.createdAt!)}' : ''}',
                                ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: ListingBottomSearchDock(
                  controller: _searchController,
                  searchBarKey: ValueKey('vote_audit_${kindKey}_search_bar'),
                  hintText: widget.isPostVotes
                      ? 'Search voter or Post ID…'
                      : 'Search voter or Comment ID…',
                  onSubmitted: _applySmartSearch,
                  batchBar: batchBar,
                  pager: ListingPagerBar(
                    page: _page,
                    canGoPrevious: _page > 1 && !_isLoading,
                    canGoNext: _hasNextPage && !_isLoading,
                    isLoading: _isLoading,
                    onPrevious: () => _loadPage(_page - 1),
                    onNext: () => _loadPage(_page + 1),
                    onJumpToPage: _loadPage,
                  ),
                  trailingActions: [
                    IconButton(
                      key: ValueKey('vote_audit_${kindKey}_filter_button'),
                      tooltip: 'Advanced vote filters',
                      onPressed: _openFilterSheet,
                      icon: const Icon(Icons.tune_rounded),
                    ),
                    IconButton(
                      tooltip: 'Refresh votes',
                      onPressed: _isLoading ? null : () => _loadPage(_page),
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// =============================================================================
// 5. USER STAFF TOOLS SHEET (Launchable from UserProfileScreen)
// =============================================================================

/// Opens the reusable User Staff Tools modal bottom sheet for [userId].
///
/// Offers User Alts correlation (`fetchUserAlts`), 1-Tap Spammer Cleanup
/// checkboxes, Add User Feedback (`positive`/`neutral`/`negative`),
/// Upload/Karma controls (with mandatory `staff_note`), inline Staff Notes
/// list/composer, Vote Trends inspector, Audit DMails (`isBdAuditor`), and
/// Admin Edit User (`isAdmin`).
Future<void> showUserStaffToolsSheet({
  required BuildContext context,
  required SiteAccount account,
  required E621ApiClient apiClient,
  required UserPermissions permissions,
  required int userId,
  String? userName,
  UserProfileDetail? profile,
  void Function(String idOrName)? onOpenUser,
  void Function(String query)? onOpenTagSearch,
  VoidCallback? onProfileMutated,
}) {
  return showAdaptiveModalSheet<void>(
    context: context,
    builder: (_) => _UserStaffToolsSheetContent(
      account: account,
      apiClient: apiClient,
      permissions: permissions,
      userId: userId,
      userName: userName ?? profile?.name,
      profile: profile,
      onOpenUser: onOpenUser,
      onOpenTagSearch: onOpenTagSearch,
      onProfileMutated: onProfileMutated,
    ),
  );
}

class _UserStaffToolsSheetContent extends StatefulWidget {
  const _UserStaffToolsSheetContent({
    super.key,
    required this.account,
    required this.apiClient,
    required this.permissions,
    required this.userId,
    this.userName,
    this.profile,
    this.embedded = false,
    this.onClear,
    this.onOpenUser,
    this.onOpenTagSearch,
    this.onProfileMutated,
  });

  final SiteAccount account;
  final E621ApiClient apiClient;
  final UserPermissions permissions;
  final int userId;
  final String? userName;
  final UserProfileDetail? profile;
  final bool embedded;
  final VoidCallback? onClear;
  final void Function(String idOrName)? onOpenUser;
  final void Function(String query)? onOpenTagSearch;
  final VoidCallback? onProfileMutated;

  @override
  State<_UserStaffToolsSheetContent> createState() =>
      _UserStaffToolsSheetContentState();
}

class _UserStaffToolsSheetContentState
    extends State<_UserStaffToolsSheetContent> {
  CancelToken? _cancelToken;
  StaffModerationApi get _staffApi => StaffModerationApi(widget.apiClient);

  // Alts state
  List<UserAltEntry> _alts = const [];
  bool _loadingAlts = false;
  String? _altsError;

  // Spammer cleanup checkboxes
  bool _clearAvatar = false;
  bool _clearProfile = false;
  bool _hideComments = false;
  bool _hideForumPosts = false;
  bool _hideBlips = false;
  bool _runningCleanup = false;

  // Feedback composer
  String _feedbackCategory = 'neutral';
  final _feedbackBodyController = TextEditingController();
  bool _submittingFeedback = false;

  // Upload / Karma controls
  final _uploadStaffNoteController = TextEditingController();
  bool _mutatingUploadControl = false;

  // Inline staff notes
  List<StaffNoteEntry> _notes = const [];
  bool _loadingNotes = false;
  String? _notesError;
  final _newNoteController = TextEditingController();
  bool _submittingNote = false;

  String get _displayName =>
      (widget.userName != null && widget.userName!.trim().isNotEmpty)
      ? widget.userName!.trim()
      : 'User #${widget.userId}';

  String get _idOrName =>
      (widget.userName != null && widget.userName!.trim().isNotEmpty)
      ? widget.userName!.trim()
      : '${widget.userId}';

  @override
  void initState() {
    super.initState();
    _cancelToken = CancelToken();
    if (widget.permissions.isModeratorPlus) {
      _loadAlts();
    }
    if (widget.permissions.isStaff) {
      _loadNotes();
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel('Disposed');
    _feedbackBodyController.dispose();
    _uploadStaffNoteController.dispose();
    _newNoteController.dispose();
    super.dispose();
  }

  int _altsGen = 0;
  int _notesGen = 0;

  Future<void> _loadAlts() async {
    final gen = ++_altsGen;
    setState(() {
      _loadingAlts = true;
      _altsError = null;
    });
    try {
      final alts = await _staffApi.fetchUserAlts(
        account: widget.account,
        userId: widget.userId,
        cancelToken: _cancelToken,
      );
      if (!mounted || gen != _altsGen) return;
      setState(() {
        _alts = alts;
        _loadingAlts = false;
      });
    } catch (error) {
      if (!mounted || gen != _altsGen) return;
      setState(() {
        _altsError = _errorText(error);
        _loadingAlts = false;
      });
    }
  }

  Future<void> _loadNotes() async {
    final gen = ++_notesGen;
    setState(() {
      _loadingNotes = true;
      _notesError = null;
    });
    try {
      final notes = await _staffApi.fetchStaffNotes(
        account: widget.account,
        userId: widget.userId,
        limit: 20,
        cancelToken: _cancelToken,
      );
      if (!mounted || gen != _notesGen) return;
      setState(() {
        _notes = notes;
        _loadingNotes = false;
      });
    } catch (error) {
      if (!mounted || gen != _notesGen) return;
      setState(() {
        _notesError = _errorText(error);
        _loadingNotes = false;
      });
    }
  }

  Future<void> _runSpammerCleanup() async {
    final actions = <(String, Future<void> Function())>[
      if (_clearAvatar)
        (
          'Clear avatar',
          () => _staffApi.clearUserAvatar(
            account: widget.account,
            userId: widget.userId,
          ),
        ),
      if (_clearProfile)
        (
          'Clear profile',
          () => _staffApi.clearUserProfile(
            account: widget.account,
            userId: widget.userId,
          ),
        ),
      if (_hideComments)
        (
          'Hide comments',
          () => _staffApi.hideUserComments(
            account: widget.account,
            userId: widget.userId,
          ),
        ),
      if (_hideForumPosts)
        (
          'Hide forum posts',
          () => _staffApi.hideUserForumPosts(
            account: widget.account,
            userId: widget.userId,
          ),
        ),
      if (_hideBlips)
        (
          'Hide blips',
          () => _staffApi.hideUserBlips(
            account: widget.account,
            userId: widget.userId,
          ),
        ),
    ];
    if (actions.isEmpty) {
      _showStaffSnack(context, 'Select at least one cleanup action.');
      return;
    }

    final confirmed = await _confirmStaffAction(
      context,
      title: 'Run Spammer Cleanup on $_displayName?',
      message:
          'Will execute ${actions.length} action(s): '
          '${actions.map((a) => a.$1).join(', ')}.',
      confirmLabel: 'Run Cleanup',
      isDestructive: true,
    );
    if (!confirmed || !mounted) return;

    setState(() => _runningCleanup = true);
    var succeeded = 0;
    final failures = <String>[];
    for (final (label, run) in actions) {
      try {
        await run();
        succeeded++;
      } catch (error) {
        failures.add('$label: ${_errorText(error)}');
      }
    }
    if (!mounted) return;
    setState(() {
      _runningCleanup = false;
      if (failures.isEmpty) {
        _clearAvatar = false;
        _clearProfile = false;
        _hideComments = false;
        _hideForumPosts = false;
        _hideBlips = false;
      }
    });
    widget.onProfileMutated?.call();
    if (failures.isEmpty) {
      _showStaffSnack(
        context,
        'Completed $succeeded cleanup action(s) on $_displayName.',
      );
    } else {
      _showStaffSnack(
        context,
        'Completed $succeeded/${actions.length}. Errors: ${failures.join('; ')}',
      );
    }
  }

  Future<void> _submitFeedback() async {
    final body = _feedbackBodyController.text.trim();
    if (body.isEmpty) {
      _showStaffSnack(context, 'Enter a feedback message first.');
      return;
    }
    setState(() => _submittingFeedback = true);
    try {
      await _staffApi.createUserFeedback(
        account: widget.account,
        userId: widget.userId,
        userName: widget.userName,
        category: _feedbackCategory,
        body: body,
      );
      if (!mounted) return;
      _feedbackBodyController.clear();
      widget.onProfileMutated?.call();
      _showStaffSnack(
        context,
        'Added $_feedbackCategory feedback for $_displayName.',
      );
    } catch (error) {
      if (mounted) _showStaffSnack(context, _errorText(error));
    } finally {
      if (mounted) setState(() => _submittingFeedback = false);
    }
  }

  Future<void> _runUploadControl({
    required bool requiresStaffNote,
    required String successMessage,
    required Future<void> Function(String staffNote) action,
  }) async {
    final note = _uploadStaffNoteController.text.trim();
    if (requiresStaffNote && note.isEmpty) {
      _showStaffSnack(
        context,
        'A mandatory staff note is required to disable uploads or karma-free.',
      );
      return;
    }
    setState(() => _mutatingUploadControl = true);
    try {
      await action(note);
      if (!mounted) return;
      if (requiresStaffNote) _uploadStaffNoteController.clear();
      widget.onProfileMutated?.call();
      _showStaffSnack(context, successMessage);
      if (widget.permissions.isStaff) _loadNotes();
    } catch (error) {
      if (mounted) _showStaffSnack(context, _errorText(error));
    } finally {
      if (mounted) setState(() => _mutatingUploadControl = false);
    }
  }

  Future<void> _createInlineNote() async {
    final body = _newNoteController.text.trim();
    if (body.isEmpty) return;
    setState(() => _submittingNote = true);
    try {
      await _staffApi.createStaffNote(
        account: widget.account,
        userId: widget.userId,
        body: body,
      );
      if (!mounted) return;
      _newNoteController.clear();
      _showStaffSnack(context, 'Staff note added.');
      await _loadNotes();
    } catch (error) {
      if (mounted) _showStaffSnack(context, _errorText(error));
    } finally {
      if (mounted) setState(() => _submittingNote = false);
    }
  }

  Future<void> _openAuditDmailsDialog() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final maxDialogHeight =
            (MediaQuery.sizeOf(dialogContext).height * 0.48).clamp(180.0, 420.0);
        return ExpressiveDialog(
          icon: Icons.mail_lock_rounded,
          title: 'Audit DMails • $_displayName',
          scrollable: false,
          content: SizedBox(
            width: 480,
            height: maxDialogHeight,
            child: FutureBuilder<List<DMailItem>>(
              future: _staffApi.fetchUserDmailsAudit(
                account: widget.account,
                userId: widget.userId,
              ),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(child: Text(_errorText(snapshot.error!)));
                }
                final dmails = snapshot.data ?? const [];
                if (dmails.isEmpty) {
                  return const Center(child: Text('No DMails found for user.'));
                }
                return ListView.separated(
                  itemCount: dmails.length,
                  separatorBuilder: (_, _) => const Divider(height: 16),
                  itemBuilder: (context, index) {
                    final mail = dmails[index];
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          mail.title,
                          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'From: ${mail.fromName ?? '#${mail.fromId ?? 0}'} → '
                          'To: ${mail.toName ?? '#${mail.toId ?? 0}'}'
                          '${mail.createdAt != null ? ' • ${_formatStaffDate(mail.createdAt!)}' : ''}',
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                        const SizedBox(height: 8),
                        DTextView(text: mail.body, baseHost: widget.account.host),
                      ],
                    );
                  },
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _openAdminEditUserDialog() async {
    final p = widget.profile;
    var selectedLevel = p?.level ?? 20;
    var verified = p?.isVerified ?? false;
    var canApprovePosts = p?.canApprovePosts ?? false;
    var canUploadFree = p?.canUploadFree ?? false;
    var noFlagging = false;
    var enablePrivacyMode = false;
    var tagWarden = false;
    var raisedFavoriteLimit = false;
    var saving = false;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => DialogControllerScope(
        initialTexts: [
          widget.userName ?? '',
          '',
          '',
          p != null ? '${p.baseUploadLimit}' : '',
        ],
        builder: (context, controllers, setDialogState) {
          final nameCtrl = controllers[0];
          final emailCtrl = controllers[1];
          final titleCtrl = controllers[2];
          final uploadLimitCtrl = controllers[3];
          return ExpressiveDialog(
            icon: Icons.manage_accounts_rounded,
            title: 'Admin Edit • $_displayName',
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    key: const ValueKey('admin_edit_user_name_field'),
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Username',
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                    key: const ValueKey('admin_edit_user_level_dropdown'),
                    initialValue: const [10, 20, 30, 40, 50, 60, 70, 80]
                            .contains(selectedLevel)
                        ? selectedLevel
                        : 20,
                    decoration: const InputDecoration(
                      labelText: 'User Level',
                    ),
                    items: const [
                      DropdownMenuItem(value: 10, child: Text('10 - Blocked')),
                      DropdownMenuItem(value: 20, child: Text('20 - Member')),
                      DropdownMenuItem(
                        value: 30,
                        child: Text('30 - Privileged'),
                      ),
                      DropdownMenuItem(
                        value: 40,
                        child: Text('40 - Former Staff'),
                      ),
                      DropdownMenuItem(value: 50, child: Text('50 - Staff')),
                      DropdownMenuItem(value: 60, child: Text('60 - Janitor')),
                      DropdownMenuItem(
                        value: 70,
                        child: Text('70 - Moderator'),
                      ),
                      DropdownMenuItem(value: 80, child: Text('80 - Admin')),
                    ],
                    onChanged: (v) {
                      if (v != null) setDialogState(() => selectedLevel = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: emailCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Email (leave blank to keep unchanged)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: titleCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Custom Title (optional)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: uploadLimitCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Base Upload Limit (optional)',
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: verified,
                    title: const Text('Verified'),
                    onChanged: (v) => setDialogState(() => verified = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: canApprovePosts,
                    title: const Text('Can Approve Posts'),
                    onChanged: (v) => setDialogState(() => canApprovePosts = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: canUploadFree,
                    title: const Text('Can Upload Free'),
                    onChanged: (v) => setDialogState(() => canUploadFree = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: noFlagging,
                    title: const Text('No Flagging'),
                    onChanged: (v) => setDialogState(() => noFlagging = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: enablePrivacyMode,
                    title: const Text('Privacy Mode'),
                    onChanged: (v) =>
                        setDialogState(() => enablePrivacyMode = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: tagWarden,
                    title: const Text('Tag Warden'),
                    onChanged: (v) => setDialogState(() => tagWarden = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: raisedFavoriteLimit,
                    title: const Text('Raised Favorite Limit'),
                    onChanged: (v) =>
                        setDialogState(() => raisedFavoriteLimit = v),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving
                    ? null
                    : () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const ValueKey('admin_edit_user_save_button'),
                onPressed: saving
                    ? null
                    : () async {
                        setDialogState(() => saving = true);
                        try {
                          await _staffApi.adminUpdateUser(
                            account: widget.account,
                            userId: widget.userId,
                            name: nameCtrl.text.trim().isEmpty
                                ? null
                                : nameCtrl.text.trim(),
                            email: emailCtrl.text.trim().isEmpty
                                ? null
                                : emailCtrl.text.trim(),
                            customTitle: titleCtrl.text.trim().isEmpty
                                ? null
                                : titleCtrl.text.trim(),
                            baseUploadLimit: int.tryParse(
                              uploadLimitCtrl.text.trim(),
                            ),
                            level: selectedLevel,
                            verified: verified,
                            canApprovePosts: canApprovePosts,
                            canUploadFree: canUploadFree,
                            noFlagging: noFlagging,
                            enablePrivacyMode: enablePrivacyMode,
                            tagWarden: tagWarden,
                            raisedFavoriteLimit: raisedFavoriteLimit,
                          );
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop(true);
                          }
                        } catch (error) {
                          if (context.mounted) {
                            _showStaffSnack(context, _errorText(error));
                          }
                          if (dialogContext.mounted) {
                            setDialogState(() => saving = false);
                          }
                        }
                      },
                child: const Text('Save Changes'),
              ),
            ],
          );
        },
      ),
    );

    if (saved == true && mounted) {
      widget.onProfileMutated?.call();
      _showStaffSnack(context, 'Updated user account #${widget.userId}.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final perms = widget.permissions;

    return SafeArea(
      top: false,
      child: Column(
        children: [
          ExpressiveHeaderBar(
            icon: Icons.admin_panel_settings_rounded,
            title: 'Staff Tools • $_displayName',
            subtitle:
                'User #${widget.userId}'
                '${widget.profile != null ? ' • ${widget.profile!.levelString}' : ''}',
            trailing: [
              if (widget.embedded && widget.onClear != null)
                IconButton(
                  tooltip: 'Clear lookup',
                  onPressed: widget.onClear,
                  icon: const Icon(Icons.close_rounded),
                )
              else if (!widget.embedded)
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
            ],
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView(
              key: const ValueKey('user_staff_tools_sheet_list'),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                // 1. User Alts Correlation Card (Mod+)
                if (perms.isModeratorPlus) ...[
                  Card(
                    key: const ValueKey('user_staff_alts_card'),
                    elevation: 0,
                    color: colors.surfaceContainerLow,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.people_alt_rounded, size: 20),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'User Alts Correlation',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Refresh alts',
                                onPressed: _loadingAlts ? null : _loadAlts,
                                icon: const Icon(Icons.refresh_rounded),
                              ),
                            ],
                          ),
                          if (_loadingAlts)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 12),
                              child: Center(child: CircularProgressIndicator()),
                            )
                          else if (_altsError != null)
                            Text(
                              _altsError!,
                              style: TextStyle(color: colors.error),
                            )
                          else if (_alts.isEmpty)
                            Text(
                              'No correlated alt accounts detected.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            )
                          else
                            Column(
                              children: [
                                for (final alt in _alts)
                                  ListTile(
                                    key: ValueKey('user_alt_row_${alt.userId}'),
                                    contentPadding: EdgeInsets.zero,
                                    title: Text(
                                      '${alt.displayUser} (#${alt.userId})',
                                      style: theme.textTheme.bodyLarge?.copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    subtitle: Text(
                                      'Score: ${alt.score.toStringAsFixed(2)} • '
                                      'Exact IPs: ${alt.sharedExact} • '
                                      'Subnet: ${alt.sharedSubnet}/${alt.totalIps}',
                                    ),
                                    trailing: Wrap(
                                      spacing: 8,
                                      runSpacing: 4,
                                      children: [
                                        if (alt.concurrent)
                                          const AppStatusPill(
                                            label: 'Concurrent',
                                            tone: AppStatusTone.error,
                                          ),
                                        if (alt.handoff)
                                          const AppStatusPill(
                                            label: 'Handoff',
                                            tone: AppStatusTone.tertiary,
                                          ),
                                      ],
                                    ),
                                    onTap: widget.onOpenUser != null
                                        ? () => widget.onOpenUser!(
                                            '${alt.userId}',
                                          )
                                        : null,
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // 2. 1-Tap Spammer Cleanup (Mod+)
                  Card(
                    key: const ValueKey('user_staff_spammer_cleanup_card'),
                    elevation: 0,
                    color: colors.surfaceContainerLow,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.cleaning_services_rounded,
                                size: 20,
                                color: colors.error,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '1-Tap Spammer Cleanup',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: _runningCleanup
                                    ? null
                                    : () => setState(() {
                                        final allSelected =
                                            _clearAvatar &&
                                            _clearProfile &&
                                            _hideComments &&
                                            _hideForumPosts &&
                                            _hideBlips;
                                        final next = !allSelected;
                                        _clearAvatar = next;
                                        _clearProfile = next;
                                        _hideComments = next;
                                        _hideForumPosts = next;
                                        _hideBlips = next;
                                      }),
                                child: const Text('Toggle all'),
                              ),
                            ],
                          ),
                          CheckboxListTile(
                            key: const ValueKey('cleanup_clear_avatar'),
                            contentPadding: EdgeInsets.zero,
                            value: _clearAvatar,
                            title: const Text('Clear avatar'),
                            onChanged: _runningCleanup
                                ? null
                                : (v) =>
                                      setState(() => _clearAvatar = v ?? false),
                          ),
                          CheckboxListTile(
                            key: const ValueKey('cleanup_clear_profile'),
                            contentPadding: EdgeInsets.zero,
                            value: _clearProfile,
                            title: const Text('Clear profile'),
                            onChanged: _runningCleanup
                                ? null
                                : (v) => setState(
                                    () => _clearProfile = v ?? false,
                                  ),
                          ),
                          CheckboxListTile(
                            key: const ValueKey('cleanup_hide_comments'),
                            contentPadding: EdgeInsets.zero,
                            value: _hideComments,
                            title: const Text('Hide comments'),
                            onChanged: _runningCleanup
                                ? null
                                : (v) => setState(
                                    () => _hideComments = v ?? false,
                                  ),
                          ),
                          CheckboxListTile(
                            key: const ValueKey('cleanup_hide_forum_posts'),
                            contentPadding: EdgeInsets.zero,
                            value: _hideForumPosts,
                            title: const Text('Hide forum posts'),
                            onChanged: _runningCleanup
                                ? null
                                : (v) => setState(
                                    () => _hideForumPosts = v ?? false,
                                  ),
                          ),
                          CheckboxListTile(
                            key: const ValueKey('cleanup_hide_blips'),
                            contentPadding: EdgeInsets.zero,
                            value: _hideBlips,
                            title: const Text('Hide blips'),
                            onChanged: _runningCleanup
                                ? null
                                : (v) =>
                                      setState(() => _hideBlips = v ?? false),
                          ),
                          const SizedBox(height: 8),
                          FilledButton.icon(
                            key: const ValueKey('cleanup_run_button'),
                            style: FilledButton.styleFrom(
                              backgroundColor: colors.error,
                              foregroundColor: colors.onError,
                            ),
                            onPressed:
                                _runningCleanup ? null : _runSpammerCleanup,
                            icon: const Icon(Icons.bolt_rounded, size: 18),
                            label: Text(
                              _runningCleanup
                                  ? 'Running cleanup…'
                                  : 'Run Cleanup',
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              OutlinedButton.icon(
                                onPressed: () async {
                                  final ok = await _confirmStaffAction(
                                    context,
                                    title: 'Revert tag edits?',
                                    message:
                                        'Reverts recent post tag edits made by $_displayName.',
                                    confirmLabel: 'Revert Edits',
                                    isDestructive: true,
                                  );
                                  if (!ok || !context.mounted) return;
                                  try {
                                    await _staffApi.revertUserEdits(
                                      account: widget.account,
                                      userId: widget.userId,
                                    );
                                    if (context.mounted) {
                                      _showStaffSnack(
                                        context,
                                        'Queued tag edit revert for $_displayName.',
                                      );
                                    }
                                  } catch (error) {
                                    if (context.mounted) {
                                      _showStaffSnack(
                                        context,
                                        _errorText(error),
                                      );
                                    }
                                  }
                                },
                                icon: const Icon(Icons.history_rounded, size: 16),
                                label: const Text('Revert Tag Edits'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () async {
                                  try {
                                    await _staffApi.fixUserCounts(
                                      account: widget.account,
                                      idOrName: _idOrName,
                                    );
                                    if (context.mounted) {
                                      _showStaffSnack(
                                        context,
                                        'Fixed cached counters for $_displayName.',
                                      );
                                    }
                                  } catch (error) {
                                    if (context.mounted) {
                                      _showStaffSnack(
                                        context,
                                        _errorText(error),
                                      );
                                    }
                                  }
                                },
                                icon: const Icon(
                                  Icons.build_circle_outlined,
                                  size: 16,
                                ),
                                label: const Text('Fix Counts'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // 3. Add User Feedback (Mod+)
                  Card(
                    key: const ValueKey('user_staff_feedback_card'),
                    elevation: 0,
                    color: colors.surfaceContainerLow,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Add User Feedback',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            key: const ValueKey('feedback_category_segmented'),
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final (value, label) in const [
                                ('positive', 'Positive'),
                                ('neutral', 'Neutral'),
                                ('negative', 'Negative'),
                              ])
                                ChoiceChip(
                                  label: Text(label),
                                  selected: _feedbackCategory == value,
                                  onSelected: (selected) {
                                    if (selected) {
                                      setState(
                                        () => _feedbackCategory = value,
                                      );
                                    }
                                  },
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            key: const ValueKey('feedback_body_field'),
                            controller: _feedbackBodyController,
                            minLines: 2,
                            maxLines: 5,
                            decoration: const InputDecoration(
                              labelText: 'Feedback body (DText)',
                            ),
                          ),
                          const SizedBox(height: 12),
                          FilledButton.tonalIcon(
                            key: const ValueKey('feedback_submit_button'),
                            onPressed:
                                _submittingFeedback ? null : _submitFeedback,
                            icon: const Icon(
                              Icons.rate_review_rounded,
                              size: 18,
                            ),
                            label: const Text('Add Feedback'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                // 4. Upload / Karma Controls (Janitor+)
                if (perms.isJanitorPlus) ...[
                  Card(
                    key: const ValueKey('user_staff_upload_karma_card'),
                    elevation: 0,
                    color: colors.surfaceContainerLow,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Upload & Karma Controls',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            key: const ValueKey(
                              'upload_control_staff_note_field',
                            ),
                            controller: _uploadStaffNoteController,
                            minLines: 2,
                            maxLines: 4,
                            decoration: const InputDecoration(
                              labelText: 'Staff note (required to disable)',
                              hintText:
                                  'Document reason before disabling uploads or karma-free…',
                            ),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton.tonal(
                                key: const ValueKey('disable_uploads_button'),
                                onPressed: _mutatingUploadControl
                                    ? null
                                    : () => _runUploadControl(
                                        requiresStaffNote: true,
                                        successMessage:
                                            'Disabled uploads for $_displayName.',
                                        action: (note) =>
                                            _staffApi.disableUserUploads(
                                              account: widget.account,
                                              idOrName: _idOrName,
                                              staffNoteBody: note,
                                            ),
                                      ),
                                child: const Text('Disable Uploads'),
                              ),
                              OutlinedButton(
                                key: const ValueKey('toggle_uploads_button'),
                                onPressed: _mutatingUploadControl
                                    ? null
                                    : () => _runUploadControl(
                                        requiresStaffNote: false,
                                        successMessage:
                                            'Toggled upload permission for $_displayName.',
                                        action: (_) =>
                                            _staffApi.toggleUserUploads(
                                              account: widget.account,
                                              idOrName: _idOrName,
                                            ),
                                      ),
                                child: const Text('Toggle Uploads'),
                              ),
                              FilledButton.tonal(
                                key: const ValueKey(
                                  'disable_karma_free_button',
                                ),
                                onPressed: _mutatingUploadControl
                                    ? null
                                    : () => _runUploadControl(
                                        requiresStaffNote: true,
                                        successMessage:
                                            'Disabled karma-free for $_displayName.',
                                        action: (note) =>
                                            _staffApi.disableUserKarmaFree(
                                              account: widget.account,
                                              idOrName: _idOrName,
                                              staffNoteBody: note,
                                            ),
                                      ),
                                child: const Text('Disable Karma-Free'),
                              ),
                              OutlinedButton(
                                key: const ValueKey('toggle_karma_free_button'),
                                onPressed: _mutatingUploadControl
                                    ? null
                                    : () => _runUploadControl(
                                        requiresStaffNote: false,
                                        successMessage:
                                            'Toggled karma-free for $_displayName.',
                                        action: (_) =>
                                            _staffApi.toggleUserKarmaFree(
                                              account: widget.account,
                                              idOrName: _idOrName,
                                            ),
                                      ),
                                child: const Text('Toggle Karma-Free'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                // 5. Inline Staff Notes (Staff+)
                if (perms.isStaff) ...[
                  Card(
                    key: const ValueKey('user_staff_notes_card'),
                    elevation: 0,
                    color: colors.surfaceContainerLow,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.sticky_note_2_rounded, size: 20),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Staff Notes',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Refresh notes',
                                onPressed: _loadingNotes ? null : _loadNotes,
                                icon: const Icon(Icons.refresh_rounded),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final textScale =
                                  MediaQuery.textScalerOf(context).scale(14.0) /
                                  14.0;
                              final field = TextField(
                                key: const ValueKey('inline_staff_note_field'),
                                controller: _newNoteController,
                                decoration: const InputDecoration(
                                  hintText: 'Add internal staff note…',
                                ),
                              );
                              final button = FilledButton.tonal(
                                key: const ValueKey(
                                  'inline_staff_note_add_button',
                                ),
                                onPressed:
                                    _submittingNote ? null : _createInlineNote,
                                child: const Text('Add'),
                              );
                              if (constraints.maxWidth < 340 ||
                                  textScale >= 1.5) {
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    field,
                                    const SizedBox(height: 8),
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: button,
                                    ),
                                  ],
                                );
                              }
                              return Row(
                                children: [
                                  Expanded(child: field),
                                  const SizedBox(width: 8),
                                  button,
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: 12),
                          if (_loadingNotes)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 12),
                              child: Center(child: CircularProgressIndicator()),
                            )
                          else if (_notesError != null)
                            Text(
                              _notesError!,
                              style: TextStyle(color: colors.error),
                            )
                          else if (_notes.isEmpty)
                            Text(
                              'No staff notes recorded for this user.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            )
                          else
                            Column(
                              children: [
                                for (final note in _notes)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        color: colors.surfaceContainerHigh,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '${note.creatorName ?? 'Staff #${note.creatorId}'}'
                                            '${note.createdAt != null ? ' • ${_formatStaffDate(note.createdAt!)}' : ''}',
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                                  color:
                                                      colors.onSurfaceVariant,
                                                ),
                                          ),
                                          const SizedBox(height: 4),
                                          DTextView(
                                            text: note.body,
                                            baseHost: widget.account.host,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                // 6. Quick Actions: Vote Trends, Audit DMails, Admin Edit User
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (perms.isStaff)
                      FilledButton.tonalIcon(
                        key: const ValueKey('user_staff_vote_trends_button'),
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => VoteTrendsScreen(
                                apiClient: widget.apiClient,
                                initialAccount: widget.account,
                                initialUser: _idOrName,
                                isPreviewMode: _isPreviewPermissions(
                                  widget.permissions,
                                ),
                                onOpenUser: widget.onOpenUser,
                                onOpenTagSearch: widget.onOpenTagSearch,
                              ),
                            ),
                          );
                        },
                        icon: const Icon(Icons.query_stats_rounded, size: 18),
                        label: const Text('Vote Trends'),
                      ),
                    if (perms.isBdAuditor)
                      FilledButton.tonalIcon(
                        key: const ValueKey('user_staff_audit_dmails_button'),
                        onPressed: _openAuditDmailsDialog,
                        icon: const Icon(Icons.mail_lock_rounded, size: 18),
                        label: const Text('Audit DMails'),
                      ),
                    if (perms.isAdmin) ...[
                      FilledButton.icon(
                        key: const ValueKey('user_staff_admin_edit_button'),
                        onPressed: _openAdminEditUserDialog,
                        icon: const Icon(
                          Icons.manage_accounts_rounded,
                          size: 18,
                        ),
                        label: const Text('Admin Edit User'),
                      ),
                      OutlinedButton.icon(
                        key: const ValueKey(
                          'user_staff_flush_favorites_button',
                        ),
                        onPressed: () async {
                          final ok = await _confirmStaffAction(
                            context,
                            title: 'Flush all favorites for $_displayName?',
                            message:
                                'Removes every favorite from this user account.',
                            confirmLabel: 'Flush Favorites',
                            isDestructive: true,
                          );
                          if (!ok || !context.mounted) return;
                          try {
                            await _staffApi.flushUserFavorites(
                              account: widget.account,
                              idOrName: _idOrName,
                            );
                            if (context.mounted) {
                              _showStaffSnack(
                                context,
                                'Flushed favorites for $_displayName.',
                              );
                            }
                          } catch (error) {
                            if (context.mounted) {
                              _showStaffSnack(context, _errorText(error));
                            }
                          }
                        },
                        icon: const Icon(Icons.heart_broken_rounded, size: 18),
                        label: const Text('Flush Favorites'),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// 6. STAFF NOTES SCREEN (Staff+)
// =============================================================================

/// Internal Staff Notes directory with search filters, Hide System Notes and
/// Include Deleted toggles, and full create/edit/soft-delete/undelete support.
class StaffNotesScreen extends StatefulWidget {
  const StaffNotesScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.initialUserName,
    this.isPreviewMode = false,
    this.onOpenAccountSwitcher,
    this.onOpenUser,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final String? initialUserName;
  final bool isPreviewMode;
  final VoidCallback? onOpenAccountSwitcher;
  final void Function(String idOrName)? onOpenUser;

  @override
  State<StaffNotesScreen> createState() => _StaffNotesScreenState();
}

class _StaffNotesScreenState extends State<StaffNotesScreen> {
  CancelToken? _cancelToken;
  late final TextEditingController _userController;
  final _bodyController = TextEditingController();
  bool _hideSystemNotes = false;
  bool _includeDeleted = false;
  List<StaffNoteEntry> _notes = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;

  static const int _pageSize = 40;

  StaffModerationApi get _staffApi => StaffModerationApi(widget.apiClient);

  @override
  void initState() {
    super.initState();
    _userController = TextEditingController(text: widget.initialUserName ?? '');
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _userController.dispose();
    _bodyController.dispose();
    super.dispose();
  }

  void _handleAccountChanged() => _loadPage(1);

  Future<void> _loadPage(int page) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final fetched = await _staffApi.fetchStaffNotes(
        account: account,
        userName: _userController.text.trim().isEmpty
            ? null
            : _userController.text.trim(),
        bodyMatches: _bodyController.text.trim().isEmpty
            ? null
            : _bodyController.text.trim(),
        withoutSystemUser: _hideSystemNotes ? true : null,
        includeDeleted: _includeDeleted ? true : null,
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _notes = fetched;
        _page = page;
        _hasNextPage = fetched.length >= _pageSize;
        _isLoading = false;
      });
    } on DioException catch (error) {
      if (CancelToken.isCancel(error) || !mounted) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Staff+',
          isPreviewMode: widget.isPreviewMode,
        );
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Staff+',
          isPreviewMode: widget.isPreviewMode,
        );
        _isLoading = false;
      });
    }
  }

  Future<void> _openCreateOrEditDialog({StaffNoteEntry? existing}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    var saving = false;
    String? userIdError;
    String? bodyError;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => DialogControllerScope(
        initialTexts: [
          existing != null ? '${existing.userId}' : '',
          existing?.body ?? '',
        ],
        builder: (context, controllers, setDialogState) {
          final userIdCtrl = controllers[0];
          final bodyCtrl = controllers[1];
          return ExpressiveDialog(
            icon: Icons.sticky_note_2_rounded,
            title: existing == null
                ? 'New Staff Note'
                : 'Edit Staff Note #${existing.id}',
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (existing == null) ...[
                    TextField(
                      key: const ValueKey('staff_note_dialog_user_id'),
                      controller: userIdCtrl,
                      keyboardType: TextInputType.number,
                      onChanged: (_) {
                        if (userIdError != null) {
                          setDialogState(() => userIdError = null);
                        }
                      },
                      decoration: InputDecoration(
                        labelText: 'Target User ID',
                        errorText: userIdError,
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextField(
                    key: const ValueKey('staff_note_dialog_body'),
                    controller: bodyCtrl,
                    minLines: 3,
                    maxLines: 7,
                    onChanged: (_) {
                      if (bodyError != null) {
                        setDialogState(() => bodyError = null);
                      }
                    },
                    decoration: InputDecoration(
                      labelText: 'Note body (DText)',
                      errorText: bodyError,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving
                    ? null
                    : () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const ValueKey('staff_note_dialog_submit'),
                onPressed: saving
                    ? null
                    : () async {
                        final body = bodyCtrl.text.trim();
                        int? parsedUserId;
                        if (existing == null) {
                          parsedUserId = int.tryParse(userIdCtrl.text.trim());
                        }
                        final hasInvalidUser =
                            existing == null &&
                            (parsedUserId == null || parsedUserId <= 0);
                        final hasEmptyBody = body.isEmpty;
                        if (hasInvalidUser || hasEmptyBody) {
                          setDialogState(() {
                            userIdError = hasInvalidUser
                                ? 'Enter a valid numeric Target User ID.'
                                : null;
                            bodyError = hasEmptyBody
                                ? 'Note body cannot be empty.'
                                : null;
                          });
                          return;
                        }
                        setDialogState(() => saving = true);
                        try {
                          if (existing == null) {
                            await _staffApi.createStaffNote(
                              account: account,
                              userId: parsedUserId,
                              body: body,
                            );
                          } else {
                            await _staffApi.updateStaffNote(
                              account: account,
                              noteId: existing.id,
                              body: body,
                            );
                          }
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop(true);
                          }
                        } catch (error) {
                          if (context.mounted) {
                            _showStaffSnack(
                              context,
                              _errorText(
                                error,
                                requiredRole: 'Staff+',
                                isPreviewMode: widget.isPreviewMode,
                              ),
                            );
                          }
                          if (dialogContext.mounted) {
                            setDialogState(() => saving = false);
                          }
                        }
                      },
                child: Text(existing == null ? 'Create' : 'Save'),
              ),
            ],
          );
        },
      ),
    );

    if (saved == true && mounted) {
      _showStaffSnack(
        context,
        existing == null ? 'Staff note created.' : 'Staff note updated.',
      );
      await _loadPage(_page);
    }
  }

  Future<void> _openBodyFilterSheet() async {
    final result = await showAdaptiveModalSheet<String>(
      context: context,
      bottomSheetHeightFactor: null,
      builder: (sheetContext) => DialogControllerScope(
        initialTexts: [_bodyController.text],
        builder: (context, controllers, _) {
          final ctrl = controllers[0];
          return SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ExpressiveHeaderBar(
                  icon: Icons.tune_rounded,
                  title: 'Filter Staff Notes by Body',
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        key: const ValueKey('staff_notes_body_filter'),
                        controller: ctrl,
                        autofocus: true,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (v) => Navigator.of(sheetContext).pop(v),
                        decoration: const InputDecoration(
                          labelText: 'Body matches',
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: () => Navigator.of(sheetContext).pop(''),
                            child: const Text('Clear'),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: () =>
                                Navigator.of(sheetContext).pop(ctrl.text),
                            child: const Text('Apply'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (result == null || !mounted) return;
    setState(() => _bodyController.text = result.trim());
    await _loadPage(1);
  }

  Future<void> _toggleDelete(StaffNoteEntry note) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    try {
      if (note.isDeleted) {
        await _staffApi.undeleteStaffNote(account: account, noteId: note.id);
        if (mounted) _showStaffSnack(context, 'Restored note #${note.id}.');
      } else {
        await _staffApi.deleteStaffNote(account: account, noteId: note.id);
        if (mounted) _showStaffSnack(context, 'Soft-deleted note #${note.id}.');
      }
      if (mounted) await _loadPage(_page);
    } catch (error) {
      if (mounted) _showStaffSnack(context, _errorText(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.accountRepository.activeAccount;
    final host = account?.host ?? 'https://e621.net';
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
    );
    final activeBodyFilter = _bodyController.text.trim();

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !StaffEmbeddedPaneScope.isEmbeddedOf(
          context,
        ),
        title: const Text('Staff Notes'),
      ),
      body: ListingSignInGate(
        accountRepository: widget.accountRepository,
        sectionTitle: 'Staff Notes',
        description: 'Sign in as Staff+ to view and manage internal notes.',
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        signedInChild: Column(
          children: [
            ListingTopFilterBar(
              child: ListingFilterChipStrip.chips(
                chips: [
                  FilterChip(
                    key: const ValueKey('staff_notes_hide_system_chip'),
                    label: const Text('Hide system notes'),
                    selected: _hideSystemNotes,
                    onSelected: (selected) {
                      setState(() => _hideSystemNotes = selected);
                      _loadPage(1);
                    },
                  ),
                  FilterChip(
                    key: const ValueKey('staff_notes_include_deleted_chip'),
                    label: const Text('Include deleted'),
                    selected: _includeDeleted,
                    onSelected: (selected) {
                      setState(() => _includeDeleted = selected);
                      _loadPage(1);
                    },
                  ),
                  if (activeBodyFilter.isNotEmpty)
                    InputChip(
                      label: Text('Body: $activeBodyFilter'),
                      onPressed: _openBodyFilterSheet,
                      onDeleted: () {
                        setState(() => _bodyController.clear());
                        _loadPage(1);
                      },
                    ),
                ],
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  ListingStateBody(
                    isLoading: _isLoading,
                    isEmpty: _notes.isEmpty,
                    error: _error,
                    emptyLabel: 'No staff notes found.',
                    onRetry: () => _loadPage(_page),
                    child: RefreshIndicator(
                      onRefresh: () => _loadPage(_page),
                      child: ListView.separated(
                        padding: EdgeInsets.fromLTRB(
                          12,
                          12,
                          12,
                          bottomClearance,
                        ),
                        itemCount: _notes.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final note = _notes[index];
                          final colors = Theme.of(context).colorScheme;
                          final targetLabel =
                              'Target: ${note.userName ?? 'User #${note.userId}'}';
                          return Card(
                            key: ValueKey('staff_note_card_${note.id}'),
                            elevation: 0,
                            color: note.isDeleted
                                ? colors.errorContainer.withValues(alpha: 0.35)
                                : colors.surfaceContainerLow,
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      if (widget.onOpenUser != null)
                                        ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            minWidth: 44,
                                            minHeight: 44,
                                          ),
                                          child: InkWell(
                                            key: ValueKey(
                                              'staff_note_target_user_${note.id}',
                                            ),
                                            borderRadius:
                                                BorderRadius.circular(12),
                                            onTap: () => widget.onOpenUser!(
                                              note.userName ?? '${note.userId}',
                                            ),
                                            child: Center(
                                              widthFactor: 1,
                                              heightFactor: 1,
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 4,
                                                  vertical: 8,
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Text(
                                                      targetLabel,
                                                      style: Theme.of(context)
                                                          .textTheme
                                                          .titleSmall
                                                          ?.copyWith(
                                                            fontWeight:
                                                                FontWeight.w700,
                                                            color:
                                                                colors.primary,
                                                          ),
                                                    ),
                                                    const SizedBox(width: 4),
                                                    Icon(
                                                      Icons.open_in_new_rounded,
                                                      size: 16,
                                                      color: colors.primary,
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                        )
                                      else
                                        Text(
                                          targetLabel,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleSmall
                                              ?.copyWith(
                                                fontWeight: FontWeight.w700,
                                              ),
                                        ),
                                      if (note.isDeleted)
                                        const AppStatusPill(
                                          label: 'DELETED',
                                          tone: AppStatusTone.error,
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'By ${note.creatorName ?? 'Staff #${note.creatorId}'}'
                                    '${note.createdAt != null ? ' • ${_formatStaffDate(note.createdAt!)}' : ''}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(
                                          color: colors.onSurfaceVariant,
                                        ),
                                  ),
                                  const SizedBox(height: 8),
                                  DTextView(text: note.body, baseHost: host),
                                  const SizedBox(height: 12),
                                  Wrap(
                                    spacing: 8,
                                    children: [
                                      TextButton.icon(
                                        key: ValueKey(
                                          'staff_note_edit_${note.id}',
                                        ),
                                        onPressed: () =>
                                            _openCreateOrEditDialog(
                                          existing: note,
                                        ),
                                        icon: const Icon(
                                          Icons.edit_rounded,
                                          size: 16,
                                        ),
                                        label: const Text('Edit'),
                                      ),
                                      TextButton.icon(
                                        key: ValueKey(
                                          'staff_note_delete_${note.id}',
                                        ),
                                        onPressed: () => _toggleDelete(note),
                                        icon: Icon(
                                          note.isDeleted
                                              ? Icons
                                                    .restore_from_trash_rounded
                                              : Icons.delete_outline_rounded,
                                          size: 16,
                                        ),
                                        label: Text(
                                          note.isDeleted
                                              ? 'Undelete'
                                              : 'Delete',
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: ListingBottomSearchDock(
                      controller: _userController,
                      searchBarKey: const ValueKey('staff_notes_user_filter'),
                      hintText: 'Filter by target username…',
                      onSubmitted: (_) => _loadPage(1),
                      pager: ListingPagerBar(
                        page: _page,
                        canGoPrevious: _page > 1 && !_isLoading,
                        canGoNext: _hasNextPage && !_isLoading,
                        isLoading: _isLoading,
                        onPrevious: () => _loadPage(_page - 1),
                        onNext: () => _loadPage(_page + 1),
                        onJumpToPage: _loadPage,
                      ),
                      createButton: ListingCreateButton(
                        key: const ValueKey('staff_notes_create_fab'),
                        label: 'New Staff Note',
                        onPressed: () => _openCreateOrEditDialog(),
                      ),
                      trailingActions: [
                        IconButton(
                          key: const ValueKey('staff_notes_body_filter_button'),
                          tooltip: 'Filter by note body',
                          onPressed: _openBodyFilterSheet,
                          icon: const Icon(Icons.tune_rounded),
                        ),
                        IconButton(
                          tooltip: 'Refresh notes',
                          onPressed: _isLoading ? null : () => _loadPage(_page),
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// 7. STAFF WIKIS SCREEN (Staff+)
// =============================================================================

/// Internal Staff Wikis directory with DText create/edit, Claim/Unclaim,
/// Linked References + Bulk URL Add, and Version History + Revert.
class StaffWikisScreen extends StatefulWidget {
  const StaffWikisScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.permissions,
    this.isPreviewMode = false,
    this.onOpenAccountSwitcher,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final UserPermissions? permissions;
  final bool isPreviewMode;
  final VoidCallback? onOpenAccountSwitcher;

  @override
  State<StaffWikisScreen> createState() => _StaffWikisScreenState();
}

class _StaffWikisScreenState extends State<StaffWikisScreen> {
  CancelToken? _cancelToken;
  final _titleController = TextEditingController();
  List<StaffWikiEntry> _wikis = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;

  static const int _pageSize = 40;

  StaffModerationApi get _staffApi => StaffModerationApi(widget.apiClient);

  @override
  void initState() {
    super.initState();
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _titleController.dispose();
    super.dispose();
  }

  void _handleAccountChanged() => _loadPage(1);

  Future<void> _loadPage(int page) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final fetched = await _staffApi.fetchStaffWikis(
        account: account,
        title: _titleController.text.trim().isEmpty
            ? null
            : _titleController.text.trim(),
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _wikis = fetched;
        _page = page;
        _hasNextPage = fetched.length >= _pageSize;
        _isLoading = false;
      });
    } on DioException catch (error) {
      if (CancelToken.isCancel(error) || !mounted) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Staff+',
          isPreviewMode: widget.isPreviewMode,
        );
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Staff+',
          isPreviewMode: widget.isPreviewMode,
        );
        _isLoading = false;
      });
    }
  }

  Future<void> _openEditorDialog({StaffWikiEntry? existing}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    var saving = false;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => DialogControllerScope(
        initialTexts: [existing?.title ?? '', existing?.body ?? ''],
        builder: (context, controllers, setDialogState) {
          final titleCtrl = controllers[0];
          final bodyCtrl = controllers[1];
          return ExpressiveDialog(
            icon: Icons.menu_book_rounded,
            title: existing == null ? 'Create Staff Wiki' : 'Edit Staff Wiki',
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    key: const ValueKey('staff_wiki_editor_title'),
                    controller: titleCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Title',
                    ),
                  ),
                  const SizedBox(height: 12),
                  DTextComposerField(
                    controller: bodyCtrl,
                    labelText: 'Body (DText)',
                    minLines: 5,
                    maxLines: 10,
                    apiClient: widget.apiClient,
                    account: account,
                  ),
                ],
              ),
            ),
            actions: [
            TextButton(
              onPressed: saving
                  ? null
                  : () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const ValueKey('staff_wiki_editor_submit'),
              onPressed: saving
                  ? null
                  : () async {
                      if (titleCtrl.text.trim().isEmpty) return;
                      setDialogState(() => saving = true);
                      try {
                        final resolvedBody = resolveDTextForSubmit(
                          bodyCtrl.text,
                        ).dtext;
                        if (existing == null) {
                          await _staffApi.createStaffWiki(
                            account: account,
                            title: titleCtrl.text.trim(),
                            body: resolvedBody,
                          );
                        } else {
                          await _staffApi.updateStaffWiki(
                            account: account,
                            wikiId: existing.id,
                            title: titleCtrl.text.trim(),
                            body: resolvedBody,
                          );
                        }
                        if (dialogContext.mounted) {
                          Navigator.of(dialogContext).pop(true);
                        }
                      } catch (error) {
                        if (context.mounted) {
                          _showStaffSnack(context, _errorText(error));
                        }
                        if (dialogContext.mounted) {
                          setDialogState(() => saving = false);
                        }
                      }
                    },
              child: Text(existing == null ? 'Create' : 'Save'),
            ),
          ],
        );
        },
      ),
    );

    if (saved == true && mounted) {
      _showStaffSnack(
        context,
        existing == null ? 'Staff wiki created.' : 'Staff wiki updated.',
      );
      await _loadPage(_page);
    }
  }

  Future<void> _openDetail(StaffWikiEntry wiki) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => _StaffWikiDetailScreen(
          wiki: wiki,
          account: account,
          apiClient: widget.apiClient,
          permissions: widget.permissions,
          isPreviewMode:
              widget.isPreviewMode || _isPreviewPermissions(widget.permissions),
        ),
      ),
    );
    if (changed == true && mounted) {
      await _loadPage(_page);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
      hasFilterStrip: false,
    );

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !StaffEmbeddedPaneScope.isEmbeddedOf(
          context,
        ),
        title: const Text('Staff Wikis'),
      ),
      body: ListingSignInGate(
        accountRepository: widget.accountRepository,
        sectionTitle: 'Staff Wikis',
        description: 'Sign in as Staff+ to browse internal staff wikis.',
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        signedInChild: Stack(
          children: [
            ListingStateBody(
              isLoading: _isLoading,
              isEmpty: _wikis.isEmpty,
              error: _error,
              emptyLabel: 'No staff wikis found.',
              onRetry: () => _loadPage(_page),
              child: RefreshIndicator(
                onRefresh: () => _loadPage(_page),
                child: ListView.separated(
                  padding: EdgeInsets.fromLTRB(12, 12, 12, bottomClearance),
                  itemCount: _wikis.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final wiki = _wikis[index];
                    return Card(
                      key: ValueKey('staff_wiki_card_${wiki.id}'),
                      elevation: 0,
                      color: colors.surfaceContainerLow,
                      child: ListTile(
                        title: Text(
                          wiki.title,
                          style: Theme.of(context).textTheme.bodyLarge
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          wiki.body.replaceAll('\n', ' '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: wiki.claimantId != null
                            ? AppStatusPill(
                                label: 'Claimed #${wiki.claimantId}',
                                tone: AppStatusTone.tertiary,
                              )
                            : const Icon(Icons.chevron_right_rounded),
                        onTap: () => _openDetail(wiki),
                      ),
                    );
                  },
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: ListingBottomSearchDock(
                controller: _titleController,
                searchBarKey: const ValueKey('staff_wikis_search_field'),
                hintText: 'Search wiki title…',
                onSubmitted: (_) => _loadPage(1),
                pager: ListingPagerBar(
                  page: _page,
                  canGoPrevious: _page > 1 && !_isLoading,
                  canGoNext: _hasNextPage && !_isLoading,
                  isLoading: _isLoading,
                  onPrevious: () => _loadPage(_page - 1),
                  onNext: () => _loadPage(_page + 1),
                  onJumpToPage: _loadPage,
                ),
                createButton: ListingCreateButton(
                  key: const ValueKey('staff_wikis_create_fab'),
                  label: 'New Staff Wiki',
                  onPressed: () => _openEditorDialog(),
                ),
                trailingActions: [
                  IconButton(
                    tooltip: 'Refresh wikis',
                    onPressed: _isLoading ? null : () => _loadPage(_page),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StaffWikiDetailScreen extends StatefulWidget {
  const _StaffWikiDetailScreen({
    required this.wiki,
    required this.account,
    required this.apiClient,
    this.permissions,
    this.isPreviewMode = false,
  });

  final StaffWikiEntry wiki;
  final SiteAccount account;
  final E621ApiClient apiClient;
  final UserPermissions? permissions;
  final bool isPreviewMode;

  @override
  State<_StaffWikiDetailScreen> createState() => _StaffWikiDetailScreenState();
}

class _StaffWikiDetailScreenState extends State<_StaffWikiDetailScreen> {
  late StaffWikiEntry _wiki;
  List<StaffWikiVersionEntry> _versions = const [];
  bool _loadingVersions = true;
  bool _mutating = false;
  bool _changed = false;

  // Linked references inputs
  String _refType = 'User';
  final _refIdController = TextEditingController();
  final _bulkUrlsController = TextEditingController();
  final _removeRefIdController = TextEditingController();

  StaffModerationApi get _staffApi => StaffModerationApi(widget.apiClient);

  @override
  void initState() {
    super.initState();
    _wiki = widget.wiki;
    _loadVersions();
  }

  @override
  void dispose() {
    _refIdController.dispose();
    _bulkUrlsController.dispose();
    _removeRefIdController.dispose();
    super.dispose();
  }

  int _versionsGen = 0;

  Future<void> _loadVersions() async {
    final gen = ++_versionsGen;
    setState(() => _loadingVersions = true);
    try {
      final versions = await _staffApi.fetchStaffWikiVersions(
        account: widget.account,
        staffWikiId: _wiki.id,
      );
      if (!mounted || gen != _versionsGen) return;
      setState(() {
        _versions = versions;
        _loadingVersions = false;
      });
    } catch (_) {
      if (mounted && gen == _versionsGen) {
        setState(() => _loadingVersions = false);
      }
    }
  }

  Future<void> _toggleClaim() async {
    setState(() => _mutating = true);
    final wasUnclaimed = _wiki.claimantId == null;
    try {
      final updated = wasUnclaimed
          ? await _staffApi.claimStaffWiki(
              account: widget.account,
              wikiId: _wiki.id,
            )
          : await _staffApi.unclaimStaffWiki(
              account: widget.account,
              wikiId: _wiki.id,
            );
      StaffWikiEntry? resolved = updated;
      if (resolved == null && wasUnclaimed) {
        final knownUserId = widget.permissions?.userId;
        if (knownUserId != null && knownUserId > 0) {
          resolved = StaffWikiEntry(
            id: _wiki.id,
            creatorId: _wiki.creatorId,
            updaterId: _wiki.updaterId,
            claimantId: knownUserId,
            title: _wiki.title,
            body: _wiki.body,
            createdAt: _wiki.createdAt,
            updatedAt: _wiki.updatedAt,
          );
        } else {
          try {
            final matches = await _staffApi.fetchStaffWikis(
              account: widget.account,
              title: _wiki.title,
              limit: 20,
            );
            for (final candidate in matches) {
              if (candidate.id == _wiki.id) {
                resolved = candidate;
                break;
              }
            }
          } catch (_) {
            // Keep existing snapshot if refetch fails; do not fabricate claimantId.
          }
        }
      } else if (resolved == null && !wasUnclaimed) {
        resolved = StaffWikiEntry(
          id: _wiki.id,
          creatorId: _wiki.creatorId,
          updaterId: _wiki.updaterId,
          claimantId: null,
          title: _wiki.title,
          body: _wiki.body,
          createdAt: _wiki.createdAt,
          updatedAt: _wiki.updatedAt,
        );
      }
      if (!mounted) return;
      setState(() {
        _changed = true;
        if (resolved != null) {
          _wiki = resolved;
        }
      });
      _showStaffSnack(
        context,
        wasUnclaimed ? 'Claimed wiki.' : 'Unclaimed wiki.',
      );
    } catch (error) {
      if (mounted) {
        _showStaffSnack(
          context,
          _errorText(
            error,
            requiredRole: 'Staff+',
            isPreviewMode: widget.isPreviewMode,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _mutating = false);
    }
  }

  Future<void> _editWiki() async {
    var saving = false;

    final saved = await showDialog<({String title, String body})>(
      context: context,
      builder: (dialogContext) => DialogControllerScope(
        initialTexts: [_wiki.title, _wiki.body],
        builder: (context, controllers, setDialogState) {
          final titleCtrl = controllers[0];
          final bodyCtrl = controllers[1];
          return ExpressiveDialog(
            icon: Icons.edit_note_rounded,
            title: 'Edit Staff Wiki',
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: titleCtrl,
                    decoration: const InputDecoration(labelText: 'Title'),
                  ),
                  const SizedBox(height: 12),
                  DTextComposerField(
                    controller: bodyCtrl,
                    labelText: 'Body (DText)',
                    minLines: 5,
                    maxLines: 10,
                    apiClient: widget.apiClient,
                    account: widget.account,
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving
                    ? null
                    : () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        setDialogState(() => saving = true);
                        try {
                          final resolvedBody = resolveDTextForSubmit(
                            bodyCtrl.text,
                          ).dtext;
                          await _staffApi.updateStaffWiki(
                            account: widget.account,
                            wikiId: _wiki.id,
                            title: titleCtrl.text.trim(),
                            body: resolvedBody,
                          );
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop((
                              title: titleCtrl.text.trim(),
                              body: resolvedBody,
                            ));
                          }
                        } catch (error) {
                          if (context.mounted) {
                            _showStaffSnack(context, _errorText(error));
                          }
                          if (dialogContext.mounted) {
                            setDialogState(() => saving = false);
                          }
                        }
                      },
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );

    if (saved != null && mounted) {
      setState(() {
        _changed = true;
        _wiki = StaffWikiEntry(
          id: _wiki.id,
          creatorId: _wiki.creatorId,
          updaterId: _wiki.updaterId,
          claimantId: _wiki.claimantId,
          title: saved.title,
          body: saved.body,
          createdAt: _wiki.createdAt,
          updatedAt: DateTime.now().toUtc(),
        );
      });
      _showStaffSnack(context, 'Staff wiki updated.');
      await _loadVersions();
    }
  }

  Future<void> _addReference() async {
    final relatedId = int.tryParse(_refIdController.text.trim());
    if (relatedId == null || relatedId <= 0) {
      _showStaffSnack(context, 'Enter a valid numeric Reference ID.');
      return;
    }
    setState(() => _mutating = true);
    try {
      await _staffApi.addStaffWikiReference(
        account: widget.account,
        wikiId: _wiki.id,
        relatedType: _refType,
        relatedId: relatedId,
      );
      if (!mounted) return;
      _refIdController.clear();
      _showStaffSnack(context, 'Linked $_refType #$relatedId.');
    } catch (error) {
      if (mounted) _showStaffSnack(context, _errorText(error));
    } finally {
      if (mounted) setState(() => _mutating = false);
    }
  }

  Future<void> _bulkAddUrls() async {
    final urls = _bulkUrlsController.text.trim();
    if (urls.isEmpty) return;
    setState(() => _mutating = true);
    try {
      await _staffApi.bulkAddStaffWikiReferences(
        account: widget.account,
        wikiId: _wiki.id,
        urls: urls,
      );
      if (!mounted) return;
      _bulkUrlsController.clear();
      _showStaffSnack(context, 'Bulk URL references added.');
    } catch (error) {
      if (mounted) _showStaffSnack(context, _errorText(error));
    } finally {
      if (mounted) setState(() => _mutating = false);
    }
  }

  Future<void> _revertToVersion(StaffWikiVersionEntry version) async {
    final ok = await _confirmStaffAction(
      context,
      title: 'Revert to version #${version.id}?',
      message:
          'Restores "${version.title}" from revision #${version.id}.',
      confirmLabel: 'Revert',
    );
    if (!ok || !mounted) return;
    setState(() => _mutating = true);
    try {
      await _staffApi.revertStaffWiki(
        account: widget.account,
        wikiId: _wiki.id,
        versionId: version.id,
      );
      if (!mounted) return;
      setState(() {
        _changed = true;
        _wiki = StaffWikiEntry(
          id: _wiki.id,
          creatorId: _wiki.creatorId,
          updaterId: version.updaterId,
          claimantId: _wiki.claimantId,
          title: version.title,
          body: version.body,
          createdAt: _wiki.createdAt,
          updatedAt: DateTime.now().toUtc(),
        );
      });
      _showStaffSnack(context, 'Reverted wiki to version #${version.id}.');
      await _loadVersions();
    } catch (error) {
      if (mounted) _showStaffSnack(context, _errorText(error));
    } finally {
      if (mounted) setState(() => _mutating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_wiki.title),
          actions: [
            IconButton(
              key: const ValueKey('staff_wiki_detail_edit'),
              tooltip: 'Edit wiki',
              onPressed: _mutating ? null : _editWiki,
              icon: const Icon(Icons.edit_rounded),
            ),
            IconButton(
              tooltip: 'Delete wiki',
              onPressed: _mutating
                  ? null
                  : () async {
                      final ok = await _confirmStaffAction(
                        context,
                        title: 'Delete "${_wiki.title}"?',
                        message: 'Deletes this staff wiki page.',
                        confirmLabel: 'Delete',
                        isDestructive: true,
                      );
                      if (!ok || !context.mounted) return;
                      try {
                        await _staffApi.deleteStaffWiki(
                          account: widget.account,
                          wikiId: _wiki.id,
                        );
                        if (context.mounted) {
                          Navigator.of(context).pop(true);
                        }
                      } catch (error) {
                        if (context.mounted) {
                          _showStaffSnack(context, _errorText(error));
                        }
                      }
                    },
              icon: const Icon(Icons.delete_outline_rounded),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                AppStatusPill(
                  label: _wiki.claimantId != null
                      ? 'Claimed (#${_wiki.claimantId})'
                      : 'Unclaimed',
                  tone: _wiki.claimantId != null
                      ? AppStatusTone.tertiary
                      : AppStatusTone.neutral,
                ),
                FilledButton.tonalIcon(
                  key: const ValueKey('staff_wiki_claim_button'),
                  onPressed: _mutating ? null : _toggleClaim,
                  icon: Icon(
                    _wiki.claimantId == null
                        ? Icons.pan_tool_alt_rounded
                        : Icons.undo_rounded,
                    size: 18,
                  ),
                  label: Text(_wiki.claimantId == null ? 'Claim' : 'Unclaim'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Card(
              elevation: 0,
              color: colors.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: DTextView(
                  text: _wiki.body.isEmpty ? '_No content yet._' : _wiki.body,
                  baseHost: widget.account.host,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              elevation: 0,
              color: colors.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Linked References',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 12),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final textScale =
                            MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
                        final dropdown = DropdownButton<String>(
                          value: _refType,
                          items: const [
                            DropdownMenuItem(
                              value: 'User',
                              child: Text('User'),
                            ),
                            DropdownMenuItem(
                              value: 'Artist',
                              child: Text('Artist'),
                            ),
                            DropdownMenuItem(
                              value: 'StaffWiki',
                              child: Text('StaffWiki'),
                            ),
                          ],
                          onChanged: (v) {
                            if (v != null) setState(() => _refType = v);
                          },
                        );
                        final idField = TextField(
                          key: const ValueKey('staff_wiki_ref_id_field'),
                          controller: _refIdController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Related ID',
                          ),
                        );
                        final linkBtn = FilledButton.tonal(
                          key: const ValueKey('staff_wiki_add_ref_button'),
                          onPressed: _mutating ? null : _addReference,
                          child: const Text('Link'),
                        );
                        if (constraints.maxWidth < 340 || textScale >= 1.5) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              dropdown,
                              const SizedBox(height: 8),
                              idField,
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerRight,
                                child: linkBtn,
                              ),
                            ],
                          );
                        }
                        return Row(
                          children: [
                            dropdown,
                            const SizedBox(width: 8),
                            Expanded(child: idField),
                            const SizedBox(width: 8),
                            linkBtn,
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const ValueKey('staff_wiki_bulk_urls_field'),
                      controller: _bulkUrlsController,
                      minLines: 2,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        labelText: 'Bulk Add URLs (one per line)',
                      ),
                    ),
                    const SizedBox(height: 8),
                    FilledButton.tonalIcon(
                      key: const ValueKey('staff_wiki_bulk_urls_button'),
                      onPressed: _mutating ? null : _bulkAddUrls,
                      icon: const Icon(Icons.add_link_rounded, size: 18),
                      label: const Text('Bulk Add URLs'),
                    ),
                    const SizedBox(height: 12),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final textScale =
                            MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
                        final removeField = TextField(
                          controller: _removeRefIdController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Remove Reference ID',
                          ),
                        );
                        final removeBtn = OutlinedButton(
                          onPressed: _mutating
                              ? null
                              : () async {
                                  final refId = int.tryParse(
                                    _removeRefIdController.text.trim(),
                                  );
                                  if (refId == null || refId <= 0) return;
                                  try {
                                    await _staffApi.deleteStaffWikiReference(
                                      account: widget.account,
                                      wikiId: _wiki.id,
                                      referenceId: refId,
                                    );
                                    if (context.mounted) {
                                      _removeRefIdController.clear();
                                      _showStaffSnack(
                                        context,
                                        'Removed reference #$refId.',
                                      );
                                    }
                                  } catch (error) {
                                    if (context.mounted) {
                                      _showStaffSnack(
                                        context,
                                        _errorText(error),
                                      );
                                    }
                                  }
                                },
                          child: const Text('Remove'),
                        );
                        if (constraints.maxWidth < 340 || textScale >= 1.5) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              removeField,
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerRight,
                                child: removeBtn,
                              ),
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(child: removeField),
                            const SizedBox(width: 8),
                            removeBtn,
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              elevation: 0,
              color: colors.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Version History',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (_loadingVersions)
                      const Padding(
                        padding: EdgeInsets.all(12),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (_versions.isEmpty)
                      Text(
                        'No historical revisions found.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      )
                    else
                      Column(
                        children: [
                          for (final version in _versions)
                            ListTile(
                              key: ValueKey(
                                'staff_wiki_version_${version.id}',
                              ),
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                'Revision #${version.id} • ${version.title}',
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                'Updater #${version.updaterId}'
                                '${version.createdAt != null ? ' • ${_formatStaffDate(version.createdAt!)}' : ''}\n'
                                '${version.body}',
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: FilledButton.tonal(
                                key: ValueKey(
                                  'staff_wiki_revert_${version.id}',
                                ),
                                onPressed: _mutating
                                    ? null
                                    : () => _revertToVersion(version),
                                child: const Text('Revert'),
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
      ),
    );
  }
}

// =============================================================================
// 8. STAFF FILES SCREEN (Staff+)
// =============================================================================

/// Internal Staff Files manager supporting listing, uploading via
/// [AppStorageService.pickMediaFile], metadata editing, and deletion.
class StaffFilesScreen extends StatefulWidget {
  const StaffFilesScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.storageService,
    this.isPreviewMode = false,
    this.onOpenAccountSwitcher,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final AppStorageService? storageService;
  final bool isPreviewMode;
  final VoidCallback? onOpenAccountSwitcher;

  @override
  State<StaffFilesScreen> createState() => _StaffFilesScreenState();
}

class _StaffFilesScreenState extends State<StaffFilesScreen> {
  CancelToken? _cancelToken;
  final _filenameController = TextEditingController();
  List<StaffFileEntry> _files = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;

  static const int _pageSize = 40;

  StaffModerationApi get _staffApi => StaffModerationApi(widget.apiClient);
  AppStorageService get _storage =>
      widget.storageService ?? DefaultAppStorageService();

  @override
  void initState() {
    super.initState();
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _filenameController.dispose();
    super.dispose();
  }

  void _handleAccountChanged() => _loadPage(1);

  Future<void> _loadPage(int page) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final fetched = await _staffApi.fetchStaffFiles(
        account: account,
        originalFilename: _filenameController.text.trim().isEmpty
            ? null
            : _filenameController.text.trim(),
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _files = fetched;
        _page = page;
        _hasNextPage = fetched.length >= _pageSize;
        _isLoading = false;
      });
    } on DioException catch (error) {
      if (CancelToken.isCancel(error) || !mounted) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Staff+',
          isPreviewMode: widget.isPreviewMode,
        );
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Staff+',
          isPreviewMode: widget.isPreviewMode,
        );
        _isLoading = false;
      });
    }
  }

  Future<void> _openUploadDialog() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    PickedMediaFile? picked;
    var uploading = false;

    final uploaded = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => DialogControllerScope(
        initialTexts: const ['', '', ''],
        builder: (context, controllers, setDialogState) {
          final pathCtrl = controllers[0];
          final titleCtrl = controllers[1];
          final descCtrl = controllers[2];
          return ExpressiveDialog(
            icon: Icons.upload_file_rounded,
            title: 'Upload Staff File',
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton.tonalIcon(
                    key: const ValueKey('staff_file_pick_button'),
                    onPressed: uploading
                        ? null
                        : () async {
                            final file = await _storage.pickMediaFile();
                            if (file != null && dialogContext.mounted) {
                              setDialogState(() {
                                picked = file;
                                pathCtrl.text = file.path;
                                if (titleCtrl.text.trim().isEmpty) {
                                  titleCtrl.text = file.name;
                                }
                              });
                            }
                          },
                    icon: const Icon(Icons.attach_file_rounded, size: 18),
                    label: Text(
                      picked != null
                          ? 'Selected: ${picked!.name}'
                          : 'Pick Media File',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('staff_file_path_field'),
                    controller: pathCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Local file path',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('staff_file_title_field'),
                    controller: titleCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Title (optional)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('staff_file_desc_field'),
                    controller: descCtrl,
                    minLines: 2,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      labelText: 'Description (optional)',
                    ),
                  ),
                ],
              ),
            ),
            actions: [
            TextButton(
              onPressed: uploading
                  ? null
                  : () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const ValueKey('staff_file_upload_submit'),
              onPressed: uploading
                  ? null
                  : () async {
                      final path = pathCtrl.text.trim();
                      if (path.isEmpty) {
                        _showStaffSnack(context, 'Pick or enter a file path.');
                        return;
                      }
                      setDialogState(() => uploading = true);
                      try {
                        await _staffApi.uploadStaffFile(
                          account: account,
                          filePath: path,
                          filename: picked?.name,
                          title: titleCtrl.text.trim().isEmpty
                              ? null
                              : titleCtrl.text.trim(),
                          description: descCtrl.text.trim().isEmpty
                              ? null
                              : descCtrl.text.trim(),
                        );
                        if (dialogContext.mounted) {
                          Navigator.of(dialogContext).pop(true);
                        }
                      } catch (error) {
                        if (context.mounted) {
                          _showStaffSnack(context, _errorText(error));
                        }
                        if (dialogContext.mounted) {
                          setDialogState(() => uploading = false);
                        }
                      }
                    },
              child: const Text('Upload'),
            ),
          ],
        );
        },
      ),
    );

    if (uploaded == true && mounted) {
      _showStaffSnack(context, 'Staff file uploaded.');
      await _loadPage(1);
    }
  }

  Future<void> _openEditMetadataDialog(StaffFileEntry file) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    var saving = false;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => DialogControllerScope(
        initialTexts: [file.title, file.description ?? ''],
        builder: (context, controllers, setDialogState) {
          final titleCtrl = controllers[0];
          final descCtrl = controllers[1];
          return ExpressiveDialog(
            icon: Icons.edit_rounded,
            title: 'Edit File #${file.id}',
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Title',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descCtrl,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'Description',
                  ),
                ),
              ],
            ),
            actions: [
            TextButton(
              onPressed: saving
                  ? null
                  : () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      setDialogState(() => saving = true);
                      try {
                        await _staffApi.updateStaffFile(
                          account: account,
                          fileId: file.id,
                          title: titleCtrl.text.trim(),
                          description: descCtrl.text.trim(),
                        );
                        if (dialogContext.mounted) {
                          Navigator.of(dialogContext).pop(true);
                        }
                      } catch (error) {
                        if (context.mounted) {
                          _showStaffSnack(context, _errorText(error));
                        }
                        if (dialogContext.mounted) {
                          setDialogState(() => saving = false);
                        }
                      }
                    },
              child: const Text('Save'),
            ),
          ],
        );
        },
      ),
    );

    if (saved == true && mounted) {
      _showStaffSnack(context, 'Updated staff file #${file.id}.');
      await _loadPage(_page);
    }
  }

  Future<void> _deleteFile(StaffFileEntry file) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    final ok = await _confirmStaffAction(
      context,
      title: 'Delete file #${file.id}?',
      message:
          'Permanently deletes "${file.title.isNotEmpty ? file.title : file.originalFilename}".',
      confirmLabel: 'Delete',
      isDestructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await _staffApi.deleteStaffFile(account: account, fileId: file.id);
      if (mounted) {
        _showStaffSnack(context, 'Deleted staff file #${file.id}.');
        await _loadPage(_page);
      }
    } catch (error) {
      if (mounted) _showStaffSnack(context, _errorText(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
      hasFilterStrip: false,
    );

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !StaffEmbeddedPaneScope.isEmbeddedOf(
          context,
        ),
        title: const Text('Staff Files'),
      ),
      body: ListingSignInGate(
        accountRepository: widget.accountRepository,
        sectionTitle: 'Staff Files',
        description: 'Sign in as Staff+ to browse and upload internal files.',
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        signedInChild: Stack(
          children: [
            ListingStateBody(
              isLoading: _isLoading,
              isEmpty: _files.isEmpty,
              error: _error,
              emptyLabel: 'No staff files found.',
              onRetry: () => _loadPage(_page),
              child: RefreshIndicator(
                onRefresh: () => _loadPage(_page),
                child: ListView.separated(
                  padding: EdgeInsets.fromLTRB(12, 12, 12, bottomClearance),
                  itemCount: _files.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final file = _files[index];
                    final label = file.title.isNotEmpty
                        ? file.title
                        : (file.originalFilename.isNotEmpty
                              ? file.originalFilename
                              : 'File #${file.id}');
                    return Card(
                      key: ValueKey('staff_file_card_${file.id}'),
                      elevation: 0,
                      color: colors.surfaceContainerLow,
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: colors.secondaryContainer,
                          foregroundColor: colors.onSecondaryContainer,
                          child: Text(
                            file.fileExt.isEmpty
                                ? '?'
                                : file.fileExt.toUpperCase(),
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        title: Text(
                          label,
                          style: Theme.of(context).textTheme.bodyLarge
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          '${_formatFileSize(file.fileSize)} • Creator #${file.creatorId}'
                          '${file.description != null && file.description!.isNotEmpty ? '\n${file.description}' : ''}',
                        ),
                        trailing: Wrap(
                          spacing: 4,
                          children: [
                            IconButton(
                              tooltip: 'Edit metadata',
                              onPressed: () => _openEditMetadataDialog(file),
                              icon: const Icon(Icons.edit_rounded, size: 20),
                            ),
                            IconButton(
                              tooltip: 'Delete file',
                              onPressed: () => _deleteFile(file),
                              icon: Icon(
                                Icons.delete_outline_rounded,
                                size: 20,
                                color: colors.error,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: ListingBottomSearchDock(
                controller: _filenameController,
                searchBarKey: const ValueKey('staff_files_search_field'),
                hintText: 'Filter by filename…',
                onSubmitted: (_) => _loadPage(1),
                pager: ListingPagerBar(
                  page: _page,
                  canGoPrevious: _page > 1 && !_isLoading,
                  canGoNext: _hasNextPage && !_isLoading,
                  isLoading: _isLoading,
                  onPrevious: () => _loadPage(_page - 1),
                  onNext: () => _loadPage(_page + 1),
                  onJumpToPage: _loadPage,
                ),
                createButton: ListingCreateButton(
                  key: const ValueKey('staff_files_upload_fab'),
                  label: 'Upload File',
                  onPressed: _openUploadDialog,
                ),
                trailingActions: [
                  IconButton(
                    tooltip: 'Refresh files',
                    onPressed: _isLoading ? null : () => _loadPage(_page),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// 9. VOTE TRENDS SCREEN (Staff+)
// =============================================================================

/// Inspector for user voting anomalies across uploaders, tags, metatags, and
/// raw post IDs (`GET /staff/vote_trends.json`).
class VoteTrendsScreen extends StatefulWidget {
  const VoteTrendsScreen({
    super.key,
    this.accountRepository,
    this.initialAccount,
    required this.apiClient,
    this.initialUser,
    this.isPreviewMode = false,
    this.onOpenAccountSwitcher,
    this.onOpenPostId,
    this.onOpenUser,
    this.onOpenTagSearch,
  });

  final AccountRepository? accountRepository;
  final SiteAccount? initialAccount;
  final E621ApiClient apiClient;
  final String? initialUser;
  final bool isPreviewMode;
  final VoidCallback? onOpenAccountSwitcher;
  final void Function(int postId)? onOpenPostId;
  final void Function(String idOrName)? onOpenUser;
  final void Function(String query)? onOpenTagSearch;

  @override
  State<VoteTrendsScreen> createState() => _VoteTrendsScreenState();
}

class _VoteTrendsScreenState extends State<VoteTrendsScreen> {
  CancelToken? _cancelToken;
  late final TextEditingController _userController;
  final _limitController = TextEditingController();
  final _thresholdController = TextEditingController();
  final _durationController = TextEditingController();
  bool _disableNormality = false;

  List<VoteTrendEntry> _entries = const [];
  bool _isLoading = false;
  bool _hasQueried = false;
  String? _error;
  String? _lastAccountKey;

  StaffModerationApi get _staffApi => StaffModerationApi(widget.apiClient);

  SiteAccount? get _activeAccount =>
      widget.accountRepository?.activeAccount ?? widget.initialAccount;

  String? _accountSignature(SiteAccount? account) {
    if (account == null) return null;
    return '${account.id}|${account.host}|${account.isAnonymous}|${account.username ?? ''}';
  }

  @override
  void initState() {
    super.initState();
    _userController = TextEditingController(text: widget.initialUser ?? '');
    _lastAccountKey = _accountSignature(_activeAccount);
    widget.accountRepository?.addListener(_handleAccountChanged);
    if (_userController.text.trim().isNotEmpty) {
      _runQuery();
    }
  }

  @override
  void didUpdateWidget(covariant VoteTrendsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRepository != widget.accountRepository) {
      oldWidget.accountRepository?.removeListener(_handleAccountChanged);
      widget.accountRepository?.addListener(_handleAccountChanged);
      _handleAccountChanged();
    }
  }

  @override
  void dispose() {
    widget.accountRepository?.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _userController.dispose();
    _limitController.dispose();
    _thresholdController.dispose();
    _durationController.dispose();
    super.dispose();
  }

  void _handleAccountChanged() {
    final nextKey = _accountSignature(_activeAccount);
    if (nextKey == _lastAccountKey) return;
    _lastAccountKey = nextKey;
    _cancelToken?.cancel('Account changed');
    if (_userController.text.trim().isNotEmpty) {
      _runQuery();
    } else if (mounted) {
      setState(() {
        _entries = const [];
        _error = null;
        _hasQueried = false;
      });
    }
  }

  Future<void> _runQuery() async {
    final account = _activeAccount;
    final user = _userController.text.trim();
    if (account == null || account.isAnonymous || user.isEmpty) return;

    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _hasQueried = true;
      _error = null;
    });

    try {
      final results = await _staffApi.fetchVoteTrends(
        account: account,
        user: user,
        limit: int.tryParse(_limitController.text.trim()),
        threshold: int.tryParse(_thresholdController.text.trim()),
        duration: int.tryParse(_durationController.text.trim()),
        disableVoteNormality: _disableNormality ? 1 : null,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _entries = results;
        _isLoading = false;
      });
    } on DioException catch (error) {
      if (CancelToken.isCancel(error) || !mounted) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Staff+',
          isPreviewMode: widget.isPreviewMode,
        );
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Staff+',
          isPreviewMode: widget.isPreviewMode,
        );
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final body = _buildBody(context);
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !StaffEmbeddedPaneScope.isEmbeddedOf(
          context,
        ),
        title: const Text('Vote Trends Inspector'),
      ),
      body: widget.accountRepository != null
          ? ListingSignInGate(
              accountRepository: widget.accountRepository!,
              sectionTitle: 'Vote Trends',
              description: 'Sign in as Staff+ to inspect voting anomalies.',
              onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
              signedInChild: body,
            )
          : body,
    );
  }

  Future<void> _openParametersSheet() async {
    var localDisableNormality = _disableNormality;
    final applied = await showAdaptiveModalSheet<bool>(
      context: context,
      bottomSheetHeightFactor: null,
      builder: (sheetContext) => DialogControllerScope(
        initialTexts: [
          _limitController.text,
          _thresholdController.text,
          _durationController.text,
        ],
        builder: (context, controllers, setSheetState) {
          final limitCtrl = controllers[0];
          final thresholdCtrl = controllers[1];
          final durationCtrl = controllers[2];
          return SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ExpressiveHeaderBar(
                  icon: Icons.tune_rounded,
                  title: 'Vote Trend Parameters',
                ),
                const Divider(height: 1),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final textScale =
                                MediaQuery.textScalerOf(context).scale(14.0) /
                                14.0;
                            final limitField = TextField(
                              controller: limitCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Limit',
                              ),
                            );
                            final thresholdField = TextField(
                              controller: thresholdCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Threshold',
                              ),
                            );
                            final daysField = TextField(
                              controller: durationCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Days',
                              ),
                            );
                            if (constraints.maxWidth < 360 ||
                                textScale >= 1.5) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  limitField,
                                  const SizedBox(height: 8),
                                  thresholdField,
                                  const SizedBox(height: 8),
                                  daysField,
                                ],
                              );
                            }
                            return Row(
                              children: [
                                Expanded(child: limitField),
                                const SizedBox(width: 8),
                                Expanded(child: thresholdField),
                                const SizedBox(width: 8),
                                Expanded(child: daysField),
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 8),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Disable vote normality'),
                          value: localDisableNormality,
                          onChanged: (v) =>
                              setSheetState(() => localDisableNormality = v),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              onPressed: () {
                                _limitController.clear();
                                _thresholdController.clear();
                                _durationController.clear();
                                setState(() => _disableNormality = false);
                                Navigator.of(sheetContext).pop(true);
                              },
                              child: const Text('Reset'),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              onPressed: () {
                                _limitController.text = limitCtrl.text.trim();
                                _thresholdController.text = thresholdCtrl.text
                                    .trim();
                                _durationController.text = durationCtrl.text
                                    .trim();
                                setState(
                                  () =>
                                      _disableNormality = localDisableNormality,
                                );
                                Navigator.of(sheetContext).pop(true);
                              },
                              child: const Text('Apply'),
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
        },
      ),
    );
    if (applied == true && mounted && _userController.text.trim().isNotEmpty) {
      await _runQuery();
    }
  }

  Widget _buildBody(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final uploaders = _entries.where((e) => e.kind == 'uploader').toList();
    final tags = _entries.where((e) => e.kind == 'tag').toList();
    final metatags = _entries.where((e) => e.kind == 'metatag').toList();
    final postIdGroups = _entries.where((e) => e.kind == 'post_ids').toList();
    final hasParams =
        _limitController.text.trim().isNotEmpty ||
        _thresholdController.text.trim().isNotEmpty ||
        _durationController.text.trim().isNotEmpty ||
        _disableNormality;
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: false,
      hasFilterStrip: false,
    );

    return Stack(
      children: [
        !_hasQueried
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Enter a username or user ID below to analyze vote trends.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : ListingStateBody(
                isLoading: _isLoading,
                isEmpty: _entries.isEmpty,
                error: _error,
                emptyLabel: 'No vote trend anomalies found for this user.',
                onRetry: _runQuery,
                child: RefreshIndicator(
                  onRefresh: _runQuery,
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(12, 12, 12, bottomClearance),
                    children: [
                      if (uploaders.isNotEmpty) ...[
                        const AppSectionHeader(
                          icon: Icons.upload_rounded,
                          title: 'Top Voted Uploaders',
                        ),
                        const SizedBox(height: 8),
                        for (final item in uploaders)
                          Card(
                            elevation: 0,
                            color: colors.surfaceContainerLow,
                            child: ListTile(
                              key: ValueKey(
                                'vote_trends_uploader_${item.uploaderId ?? item.uploaderName ?? item.name}',
                              ),
                              title: Text(
                                item.uploaderName ??
                                    'Uploader #${item.uploaderId}',
                              ),
                              trailing: AppStatusPill(
                                label: '${item.postCount} posts',
                                tone: AppStatusTone.primary,
                              ),
                              onTap:
                                  widget.onOpenUser != null &&
                                      (item.uploaderName != null ||
                                          item.uploaderId != null)
                                  ? () => widget.onOpenUser!(
                                      item.uploaderName ?? '${item.uploaderId}',
                                    )
                                  : (widget.onOpenTagSearch != null &&
                                        item.uploaderName != null &&
                                        item.uploaderName!.isNotEmpty)
                                  ? () => widget.onOpenTagSearch!(
                                      'user:${item.uploaderName}',
                                    )
                                  : null,
                            ),
                          ),
                        const SizedBox(height: 16),
                      ],
                      if (tags.isNotEmpty) ...[
                        const AppSectionHeader(
                          icon: Icons.tag_rounded,
                          title: 'Top Voted Tags',
                        ),
                        const SizedBox(height: 8),
                        for (final item in tags)
                          Card(
                            elevation: 0,
                            color: colors.surfaceContainerLow,
                            child: ListTile(
                              title: Text(item.name),
                              subtitle: item.category != null
                                  ? Text('Category ${item.category}')
                                  : null,
                              trailing: AppStatusPill(
                                label: '${item.postCount} posts',
                                tone: AppStatusTone.secondary,
                              ),
                              onTap: widget.onOpenTagSearch != null
                                  ? () => widget.onOpenTagSearch!(item.name)
                                  : null,
                            ),
                          ),
                        const SizedBox(height: 16),
                      ],
                      if (metatags.isNotEmpty) ...[
                        const AppSectionHeader(
                          icon: Icons.filter_alt_rounded,
                          title: 'Metatag Anomalies',
                        ),
                        const SizedBox(height: 8),
                        for (final item in metatags)
                          Card(
                            elevation: 0,
                            color: colors.surfaceContainerLow,
                            child: ListTile(
                              title: Text(
                                item.name.isNotEmpty
                                    ? item.name
                                    : item.raw.toString(),
                              ),
                              trailing: AppStatusPill(
                                label: '${item.postCount} posts',
                                tone: AppStatusTone.tertiary,
                              ),
                            ),
                          ),
                        const SizedBox(height: 16),
                      ],
                      if (postIdGroups.isNotEmpty) ...[
                        const AppSectionHeader(
                          icon: Icons.grid_view_rounded,
                          title: 'Matched Post IDs',
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final group in postIdGroups)
                              for (final postId in group.postIds)
                                ActionChip(
                                  label: Text('post #$postId'),
                                  onPressed: widget.onOpenPostId != null
                                      ? () => widget.onOpenPostId!(postId)
                                      : null,
                                ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: ListingBottomSearchDock(
            controller: _userController,
            searchBarKey: const ValueKey('vote_trends_user_field'),
            hintText: 'Analyze username or user ID…',
            onSubmitted: (_) => _runQuery(),
            trailingActions: [
              IconButton(
                key: const ValueKey('vote_trends_params_button'),
                tooltip: hasParams ? 'Parameters (active)' : 'Parameters',
                onPressed: _openParametersSheet,
                icon: Icon(
                  hasParams ? Icons.tune_rounded : Icons.tune_outlined,
                ),
              ),
              IconButton(
                key: const ValueKey('vote_trends_analyze_button'),
                tooltip: 'Analyze trends',
                onPressed: _isLoading ? null : _runQuery,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// =============================================================================
// 10. TAKEDOWN WORKBENCH SCREEN (BD Staff)
// =============================================================================

/// BD Staff Takedown Workbench for browsing takedown requests, adding posts by
/// IDs or tag query with live `countMatchingPosts`, removing/clearing posts,
/// editing notes, and processing takedowns.
class TakedownWorkbenchScreen extends StatefulWidget {
  const TakedownWorkbenchScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.isPreviewMode = false,
    this.onOpenAccountSwitcher,
    this.onOpenPostId,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final bool isPreviewMode;
  final VoidCallback? onOpenAccountSwitcher;
  final void Function(int postId)? onOpenPostId;

  @override
  State<TakedownWorkbenchScreen> createState() =>
      _TakedownWorkbenchScreenState();
}

class _TakedownWorkbenchScreenState extends State<TakedownWorkbenchScreen> {
  CancelToken? _cancelToken;
  String? _statusFilter = 'pending';
  final _vericodeController = TextEditingController();
  List<TakedownItem> _takedowns = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;

  static const int _pageSize = 40;

  TaggerUploaderToolsApi get _toolsApi =>
      TaggerUploaderToolsApi(widget.apiClient);

  @override
  void initState() {
    super.initState();
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _vericodeController.dispose();
    super.dispose();
  }

  void _handleAccountChanged() => _loadPage(1);

  Future<void> _loadPage(int page) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;

    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final fetched = await _toolsApi.fetchTakedowns(
        account: account,
        status: _statusFilter,
        vericode: _vericodeController.text.trim().isEmpty
            ? null
            : _vericodeController.text.trim(),
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _takedowns = fetched;
        _page = page;
        _hasNextPage = fetched.length >= _pageSize;
        _isLoading = false;
      });
    } on DioException catch (error) {
      if (CancelToken.isCancel(error) || !mounted) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'BD Staff',
          isPreviewMode: widget.isPreviewMode,
        );
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'BD Staff',
          isPreviewMode: widget.isPreviewMode,
        );
        _isLoading = false;
      });
    }
  }

  Future<void> _openDetail(TakedownItem takedown) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => _TakedownDetailScreen(
          takedown: takedown,
          account: account,
          apiClient: widget.apiClient,
          onOpenPostId: widget.onOpenPostId,
        ),
      ),
    );
    if (changed == true && mounted) {
      await _loadPage(_page);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
    );

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !StaffEmbeddedPaneScope.isEmbeddedOf(
          context,
        ),
        title: const Text('Takedown Workbench'),
      ),
      body: ListingSignInGate(
        accountRepository: widget.accountRepository,
        sectionTitle: 'Takedown Workbench',
        description: 'Sign in as BD Staff to process takedown requests.',
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        signedInChild: Column(
          children: [
            ListingTopFilterBar(
              child: ListingFilterChipStrip.chips(
                chips: [
                  for (final entry in const <(String?, String)>[
                    (null, 'All'),
                    ('pending', 'Pending'),
                    ('approved', 'Approved'),
                    ('partial', 'Partial'),
                    ('denied', 'Denied'),
                  ])
                    ChoiceChip(
                      label: Text(entry.$2),
                      selected: _statusFilter == entry.$1,
                      onSelected: (selected) {
                        if (!selected || _statusFilter == entry.$1) return;
                        setState(() => _statusFilter = entry.$1);
                        _loadPage(1);
                      },
                    ),
                ],
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  ListingStateBody(
                    isLoading: _isLoading,
                    isEmpty: _takedowns.isEmpty,
                    error: _error,
                    emptyLabel: 'No takedowns match this filter.',
                    onRetry: () => _loadPage(_page),
                    child: RefreshIndicator(
                      onRefresh: () => _loadPage(_page),
                      child: ListView.separated(
                        padding: EdgeInsets.fromLTRB(
                          12,
                          12,
                          12,
                          bottomClearance,
                        ),
                        itemCount: _takedowns.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final td = _takedowns[index];
                          return Card(
                            key: ValueKey('takedown_card_${td.id}'),
                            elevation: 0,
                            color: colors.surfaceContainerLow,
                            child: ListTile(
                              title: Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    'Takedown #${td.id}',
                                    style: Theme.of(context).textTheme.bodyLarge
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  AppStatusPill(
                                    label: td.statusLabel,
                                    tone: td.isPending
                                        ? AppStatusTone.tertiary
                                        : AppStatusTone.secondary,
                                  ),
                                ],
                              ),
                              subtitle: Text(
                                '${td.postCount} post(s)'
                                '${td.reason != null && td.reason!.isNotEmpty ? ' • ${td.reason}' : ''}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: const Icon(Icons.chevron_right_rounded),
                              onTap: () => _openDetail(td),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: ListingBottomSearchDock(
                      controller: _vericodeController,
                      searchBarKey: const ValueKey('takedowns_vericode_field'),
                      hintText: 'Lookup by vericode…',
                      onSubmitted: (_) => _loadPage(1),
                      pager: ListingPagerBar(
                        page: _page,
                        canGoPrevious: _page > 1 && !_isLoading,
                        canGoNext: _hasNextPage && !_isLoading,
                        isLoading: _isLoading,
                        onPrevious: () => _loadPage(_page - 1),
                        onNext: () => _loadPage(_page + 1),
                        onJumpToPage: _loadPage,
                      ),
                      trailingActions: [
                        IconButton(
                          tooltip: 'Refresh takedowns',
                          onPressed: _isLoading ? null : () => _loadPage(_page),
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TakedownDetailScreen extends StatefulWidget {
  const _TakedownDetailScreen({
    required this.takedown,
    required this.account,
    required this.apiClient,
    this.onOpenPostId,
  });

  final TakedownItem takedown;
  final SiteAccount account;
  final E621ApiClient apiClient;
  final void Function(int postId)? onOpenPostId;

  @override
  State<_TakedownDetailScreen> createState() => _TakedownDetailScreenState();
}

class _TakedownDetailScreenState extends State<_TakedownDetailScreen> {
  late TakedownItem _takedown;
  final _addIdsController = TextEditingController();
  final _addTagsController = TextEditingController();
  final _removeIdsController = TextEditingController();
  late final TextEditingController _notesController;
  final _deleteReasonController = TextEditingController();
  late bool _reasonHidden;

  int? _matchingCount;
  bool _countingMatches = false;
  bool _busy = false;
  bool _changed = false;

  StaffModerationApi get _staffApi => StaffModerationApi(widget.apiClient);
  TaggerUploaderToolsApi get _toolsApi =>
      TaggerUploaderToolsApi(widget.apiClient);

  @override
  void initState() {
    super.initState();
    _takedown = widget.takedown;
    _notesController = TextEditingController(text: _takedown.notes ?? '');
    _reasonHidden = _takedown.reasonHidden;
  }

  @override
  void dispose() {
    _addIdsController.dispose();
    _addTagsController.dispose();
    _removeIdsController.dispose();
    _notesController.dispose();
    _deleteReasonController.dispose();
    super.dispose();
  }

  Future<void> _refreshTakedown() async {
    try {
      final fresh = await _toolsApi.fetchTakedownById(
        account: widget.account,
        takedownId: _takedown.id,
      );
      if (mounted) {
        setState(() {
          _takedown = fresh;
          _reasonHidden = fresh.reasonHidden;
        });
      }
    } catch (_) {
      // Keep current snapshot if detail refetch fails.
    }
  }

  Future<void> _countMatches() async {
    final query = _addTagsController.text.trim();
    if (query.isEmpty) return;
    setState(() => _countingMatches = true);
    try {
      final count = await _staffApi.takedownCountMatchingPosts(
        account: widget.account,
        takedownId: _takedown.id,
        postTags: query,
      );
      if (mounted) {
        setState(() {
          _matchingCount = count;
          _countingMatches = false;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _countingMatches = false);
        _showStaffSnack(context, _errorText(error));
      }
    }
  }

  Future<void> _addByIds() async {
    final ids = _addIdsController.text.trim();
    if (ids.isEmpty) return;
    setState(() => _busy = true);
    try {
      final result = await _staffApi.takedownAddByIds(
        account: widget.account,
        takedownId: _takedown.id,
        postIds: ids,
      );
      if (!mounted) return;
      _changed = true;
      _addIdsController.clear();
      _showStaffSnack(context, 'Added ${result.addedCount} post(s) by ID.');
      await _refreshTakedown();
    } catch (error) {
      if (mounted) _showStaffSnack(context, _errorText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addByTags() async {
    final query = _addTagsController.text.trim();
    if (query.isEmpty) return;
    setState(() => _busy = true);
    try {
      final result = await _staffApi.takedownAddByTags(
        account: widget.account,
        takedownId: _takedown.id,
        postTags: query,
      );
      if (!mounted) return;
      _changed = true;
      _showStaffSnack(
        context,
        'Added ${result.addedCount} post(s) matching "$query".',
      );
      await _refreshTakedown();
    } catch (error) {
      if (mounted) _showStaffSnack(context, _errorText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeByIds() async {
    final ids = _removeIdsController.text.trim();
    if (ids.isEmpty) return;
    setState(() => _busy = true);
    try {
      await _staffApi.takedownRemoveByIds(
        account: widget.account,
        takedownId: _takedown.id,
        postIds: ids,
      );
      if (!mounted) return;
      _changed = true;
      _removeIdsController.clear();
      _showStaffSnack(context, 'Removed specified post IDs.');
      await _refreshTakedown();
    } catch (error) {
      if (mounted) _showStaffSnack(context, _errorText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearAllPosts() async {
    final ok = await _confirmStaffAction(
      context,
      title: 'Clear all posts from Takedown #${_takedown.id}?',
      message: 'Removes every queued post from this takedown.',
      confirmLabel: 'Clear Posts',
      isDestructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final removed = await _staffApi.takedownClearPosts(
        account: widget.account,
        takedownId: _takedown.id,
      );
      if (!mounted) return;
      _changed = true;
      _showStaffSnack(context, 'Cleared $removed post(s) from takedown.');
      await _refreshTakedown();
    } catch (error) {
      if (mounted) _showStaffSnack(context, _errorText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveOrProcess({required bool process}) async {
    if (process) {
      final ok = await _confirmStaffAction(
        context,
        title: 'Process Takedown #${_takedown.id}?',
        message:
            'Processes the takedown and deletes approved posts on the server.',
        confirmLabel: 'Process Takedown',
        isDestructive: true,
      );
      if (!ok || !mounted) return;
    }

    setState(() => _busy = true);
    try {
      await _staffApi.updateTakedown(
        account: widget.account,
        takedownId: _takedown.id,
        notes: _notesController.text,
        reasonHidden: _reasonHidden,
        processTakedown: process ? true : null,
        deleteReason: _deleteReasonController.text.trim().isEmpty
            ? null
            : _deleteReasonController.text.trim(),
      );
      if (!mounted) return;
      _changed = true;
      _showStaffSnack(
        context,
        process
            ? 'Takedown #${_takedown.id} processed.'
            : 'Saved notes for Takedown #${_takedown.id}.',
      );
      await _refreshTakedown();
    } catch (error) {
      if (mounted) _showStaffSnack(context, _errorText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text('Takedown #${_takedown.id}'),
          actions: [
            IconButton(
              tooltip: 'Delete takedown',
              onPressed: _busy
                  ? null
                  : () async {
                      final ok = await _confirmStaffAction(
                        context,
                        title: 'Delete Takedown #${_takedown.id}?',
                        message: 'Permanently deletes this takedown record.',
                        confirmLabel: 'Delete',
                        isDestructive: true,
                      );
                      if (!ok || !context.mounted) return;
                      try {
                        await _staffApi.deleteTakedown(
                          account: widget.account,
                          takedownId: _takedown.id,
                        );
                        if (context.mounted) {
                          Navigator.of(context).pop(true);
                        }
                      } catch (error) {
                        if (context.mounted) {
                          _showStaffSnack(context, _errorText(error));
                        }
                      }
                    },
              icon: const Icon(Icons.delete_outline_rounded),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Card(
              elevation: 0,
              color: colors.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        AppStatusPill(
                          label: _takedown.statusLabel,
                          tone: AppStatusTone.primary,
                        ),
                        AppStatusPill(
                          label: '${_takedown.postCount} post(s)',
                          tone: AppStatusTone.neutral,
                        ),
                      ],
                    ),
                    if (_takedown.reason != null &&
                        _takedown.reason!.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Reason: ${_takedown.reason}',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                    if (_takedown.instructions != null &&
                        _takedown.instructions!.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Instructions: ${_takedown.instructions}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                    if (_takedown.postIds.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final id in _takedown.postIds.take(30))
                            ActionChip(
                              label: Text('#$id'),
                              onPressed: widget.onOpenPostId != null
                                  ? () => widget.onOpenPostId!(id)
                                  : null,
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              elevation: 0,
              color: colors.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Add & Remove Posts',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 12),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final textScale =
                            MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
                        final idsField = TextField(
                          key: const ValueKey('takedown_add_ids_field'),
                          controller: _addIdsController,
                          decoration: const InputDecoration(
                            labelText: 'Post IDs (space-separated)',
                          ),
                        );
                        final addIdsBtn = FilledButton.tonal(
                          key: const ValueKey('takedown_add_ids_button'),
                          onPressed: _busy ? null : _addByIds,
                          child: const Text('Add IDs'),
                        );
                        if (constraints.maxWidth < 340 || textScale >= 1.5) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              idsField,
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerRight,
                                child: addIdsBtn,
                              ),
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(child: idsField),
                            const SizedBox(width: 8),
                            addIdsBtn,
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const ValueKey('takedown_add_tags_field'),
                      controller: _addTagsController,
                      decoration: const InputDecoration(
                        labelText: 'Tag query',
                        hintText: 'e.g. artist_name rating:e',
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        OutlinedButton.icon(
                          key: const ValueKey('takedown_count_matches_button'),
                          onPressed: _countingMatches || _busy
                              ? null
                              : _countMatches,
                          icon: const Icon(Icons.calculate_outlined, size: 18),
                          label: const Text('Count Matches'),
                        ),
                        FilledButton.tonalIcon(
                          key: const ValueKey('takedown_add_tags_button'),
                          onPressed: _busy ? null : _addByTags,
                          icon: const Icon(Icons.playlist_add_rounded, size: 18),
                          label: const Text('Add by Tags'),
                        ),
                        if (_matchingCount != null)
                          AppStatusPill(
                            key: const ValueKey('takedown_match_count_chip'),
                            label: '$_matchingCount matching post(s)',
                            tone: AppStatusTone.tertiary,
                          ),
                      ],
                    ),
                    const Divider(height: 24),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final textScale =
                            MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
                        final removeField = TextField(
                          controller: _removeIdsController,
                          decoration: const InputDecoration(
                            labelText: 'Remove Post IDs',
                          ),
                        );
                        final removeBtn = OutlinedButton(
                          onPressed: _busy ? null : _removeByIds,
                          child: const Text('Remove'),
                        );
                        if (constraints.maxWidth < 340 || textScale >= 1.5) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              removeField,
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerRight,
                                child: removeBtn,
                              ),
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(child: removeField),
                            const SizedBox(width: 8),
                            removeBtn,
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        key: const ValueKey('takedown_clear_posts_button'),
                        onPressed: _busy ? null : _clearAllPosts,
                        icon: Icon(
                          Icons.clear_all_rounded,
                          color: colors.error,
                        ),
                        label: Text(
                          'Clear All Posts',
                          style: TextStyle(color: colors.error),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              elevation: 0,
              color: colors.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Notes & Processing',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const ValueKey('takedown_notes_field'),
                      controller: _notesController,
                      minLines: 3,
                      maxLines: 6,
                      decoration: const InputDecoration(
                        labelText: 'Staff notes',
                      ),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _reasonHidden,
                      title: const Text('Hide public reason'),
                      onChanged: _busy
                          ? null
                          : (v) => setState(() => _reasonHidden = v),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _deleteReasonController,
                      decoration: const InputDecoration(
                        labelText: 'Custom deletion reason (optional)',
                      ),
                    ),
                    const SizedBox(height: 12),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final textScale =
                            MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
                        final saveBtn = FilledButton.tonal(
                          key: const ValueKey('takedown_save_notes_button'),
                          onPressed: _busy
                              ? null
                              : () => _saveOrProcess(process: false),
                          child: const Text('Save Notes'),
                        );
                        final processBtn = FilledButton(
                          key: const ValueKey('takedown_process_button'),
                          style: FilledButton.styleFrom(
                            backgroundColor: colors.error,
                            foregroundColor: colors.onError,
                          ),
                          onPressed: _busy
                              ? null
                              : () => _saveOrProcess(process: true),
                          child: const Text('Process Takedown'),
                        );
                        if (constraints.maxWidth < 340 || textScale >= 1.5) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              saveBtn,
                              const SizedBox(height: 8),
                              processBtn,
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(child: saveBtn),
                            const SizedBox(width: 8),
                            Expanded(child: processBtn),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// 11. ADMIN GOVERNANCE SCREEN (Admin)
// =============================================================================

/// Six-tab Admin Governance Console covering IP Bans, Email Blacklists, Search
/// Trends Admin (Hourly, Blacklist CRUD, Clear Cache & Settings), Exception
/// Logs, Staff IP Addrs & Alt List, and News Updates CRUD.
class AdminGovernanceScreen extends StatefulWidget {
  const AdminGovernanceScreen({
    super.key,
    required this.accountRepository,
    required this.apiClient,
    this.initialTabIndex = 0,
    this.isPreviewMode = false,
    this.onOpenAccountSwitcher,
    this.onOpenUser,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final int initialTabIndex;
  final bool isPreviewMode;
  final VoidCallback? onOpenAccountSwitcher;
  final void Function(String idOrName)? onOpenUser;

  @override
  State<AdminGovernanceScreen> createState() => _AdminGovernanceScreenState();
}

class _AdminGovernanceScreenState extends State<AdminGovernanceScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late int _activeTabIndex;

  @override
  void initState() {
    super.initState();
    _activeTabIndex = widget.initialTabIndex.clamp(0, 5);
    _tabController = TabController(
      length: 6,
      vsync: this,
      initialIndex: _activeTabIndex,
    )..addListener(_onTabChanged);
  }

  void _onTabChanged() {
    if (!mounted) return;
    if (_tabController.indexIsChanging) {
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    }
    if (_tabController.index != _activeTabIndex) {
      setState(() => _activeTabIndex = _tabController.index);
    }
  }

  void _selectTab(int index) {
    if (_activeTabIndex != index) {
      setState(() => _activeTabIndex = index);
    }
    _tabController.animateTo(index);
  }

  @override
  void dispose() {
    _tabController
      ..removeListener(_onTabChanged)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !StaffEmbeddedPaneScope.isEmbeddedOf(
          context,
        ),
        title: const Text('Admin Governance'),
      ),
      body: ListingSignInGate(
        accountRepository: widget.accountRepository,
        sectionTitle: 'Admin Governance',
        description: 'Sign in as an Administrator to manage site governance.',
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        signedInChild: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppSegmentedPillBar<int>(
              key: const ValueKey('admin_governance_segmented_bar'),
              selectedValue: _activeTabIndex,
              onSelected: _selectTab,
              options: const [
                AppSegmentedPillOption(
                  value: 0,
                  optionKey: ValueKey('admin_tab_ip_bans'),
                  label: 'IP Bans',
                ),
                AppSegmentedPillOption(
                  value: 1,
                  optionKey: ValueKey('admin_tab_email_blacklists'),
                  label: 'Email Blacklists',
                ),
                AppSegmentedPillOption(
                  value: 2,
                  optionKey: ValueKey('admin_tab_search_trends'),
                  label: 'Search Trends',
                ),
                AppSegmentedPillOption(
                  value: 3,
                  optionKey: ValueKey('admin_tab_exception_logs'),
                  label: 'Exception Logs',
                ),
                AppSegmentedPillOption(
                  value: 4,
                  optionKey: ValueKey('admin_tab_ip_alts'),
                  label: 'IP & Alt List',
                ),
                AppSegmentedPillOption(
                  value: 5,
                  optionKey: ValueKey('admin_tab_news_updates'),
                  label: 'News Updates',
                ),
              ],
            ),
            Expanded(
              child: TabBarView(
                controller: _tabController,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  _AdminIpBansTab(
                    accountRepository: widget.accountRepository,
                    apiClient: widget.apiClient,
                    isPreviewMode: widget.isPreviewMode,
                  ),
                  _AdminEmailBlacklistsTab(
                    accountRepository: widget.accountRepository,
                    apiClient: widget.apiClient,
                    isPreviewMode: widget.isPreviewMode,
                  ),
                  _AdminSearchTrendsTab(
                    accountRepository: widget.accountRepository,
                    apiClient: widget.apiClient,
                    isPreviewMode: widget.isPreviewMode,
                  ),
                  _AdminExceptionLogsTab(
                    accountRepository: widget.accountRepository,
                    apiClient: widget.apiClient,
                    isPreviewMode: widget.isPreviewMode,
                  ),
                  _AdminIpAndAltListTab(
                    accountRepository: widget.accountRepository,
                    apiClient: widget.apiClient,
                    isPreviewMode: widget.isPreviewMode,
                    onOpenUser: widget.onOpenUser,
                  ),
                  _AdminNewsUpdatesTab(
                    accountRepository: widget.accountRepository,
                    apiClient: widget.apiClient,
                    isPreviewMode: widget.isPreviewMode,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// --- Admin Tab 1: IP Bans ---

class _AdminIpBansTab extends StatefulWidget {
  const _AdminIpBansTab({
    required this.accountRepository,
    required this.apiClient,
    this.isPreviewMode = false,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final bool isPreviewMode;

  @override
  State<_AdminIpBansTab> createState() => _AdminIpBansTabState();
}

class _AdminIpBansTabState extends State<_AdminIpBansTab>
    with AutomaticKeepAliveClientMixin {
  CancelToken? _cancelToken;
  final _ipSearchCtrl = TextEditingController();
  List<IpBanEntry> _items = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;

  static const int _pageSize = 40;

  StaffModerationApi get _staffApi => StaffModerationApi(widget.apiClient);

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _ipSearchCtrl.dispose();
    super.dispose();
  }

  void _handleAccountChanged() => _loadPage(1);

  Future<void> _loadPage(int page) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final fetched = await _staffApi.fetchIpBans(
        account: account,
        ipAddr: _ipSearchCtrl.text.trim().isEmpty
            ? null
            : _ipSearchCtrl.text.trim(),
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _items = fetched;
        _page = page;
        _hasNextPage = fetched.length >= _pageSize;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Admin',
          isPreviewMode: widget.isPreviewMode,
        );
        _isLoading = false;
      });
    }
  }

  Future<void> _createIpBan() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    var saving = false;

    final created = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => DialogControllerScope(
        initialTexts: const ['', ''],
        builder: (context, controllers, setDialogState) {
          final ipCtrl = controllers[0];
          final reasonCtrl = controllers[1];
          return ExpressiveDialog(
            icon: Icons.block_rounded,
            isDestructive: true,
            title: 'Create IP Ban',
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  key: const ValueKey('admin_ip_ban_ip_field'),
                  controller: ipCtrl,
                  decoration: const InputDecoration(
                    labelText: 'IP Address / CIDR (e.g. 203.0.113.5/32)',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('admin_ip_ban_reason_field'),
                  controller: reasonCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Reason',
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: saving
                    ? null
                    : () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const ValueKey('admin_ip_ban_submit_button'),
                onPressed: saving
                    ? null
                    : () async {
                        if (ipCtrl.text.trim().isEmpty ||
                            reasonCtrl.text.trim().isEmpty) {
                          return;
                        }
                        setDialogState(() => saving = true);
                        try {
                          await _staffApi.createIpBan(
                            account: account,
                            ipAddr: ipCtrl.text.trim(),
                            reason: reasonCtrl.text.trim(),
                          );
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop(true);
                          }
                        } catch (error) {
                          if (context.mounted) {
                            _showStaffSnack(context, _errorText(error));
                          }
                          if (dialogContext.mounted) {
                            setDialogState(() => saving = false);
                          }
                        }
                      },
                child: const Text('Ban IP'),
              ),
            ],
          );
        },
      ),
    );
    if (created == true && mounted) {
      _showStaffSnack(context, 'IP ban created.');
      await _loadPage(_page);
    }
  }

  Future<void> _deleteIpBan(IpBanEntry entry) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    final ok = await _confirmStaffAction(
      context,
      title: 'Delete IP Ban #${entry.id}?',
      message: 'Removes ban for ${entry.ipAddr ?? '#${entry.id}'}.',
      confirmLabel: 'Delete',
      isDestructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await _staffApi.deleteIpBan(account: account, ipBanId: entry.id);
      if (mounted) {
        _showStaffSnack(context, 'Deleted IP ban #${entry.id}.');
        await _loadPage(_page);
      }
    } catch (error) {
      if (mounted) {
        _showStaffSnack(
          context,
          _errorText(
            error,
            requiredRole: 'Admin',
            isPreviewMode: widget.isPreviewMode,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colors = Theme.of(context).colorScheme;
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
      hasFilterStrip: false,
    );

    return Stack(
      children: [
        ListingStateBody(
          isLoading: _isLoading,
          isEmpty: _items.isEmpty,
          error: _error,
          emptyLabel: 'No IP bans found.',
          onRetry: () => _loadPage(_page),
          child: RefreshIndicator(
            onRefresh: () => _loadPage(_page),
            child: ListView.separated(
              padding: EdgeInsets.fromLTRB(12, 12, 12, bottomClearance),
              itemCount: _items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final entry = _items[index];
                return Card(
                  key: ValueKey('admin_ip_ban_card_${entry.id}'),
                  elevation: 0,
                  color: colors.surfaceContainerLow,
                  child: ListTile(
                    title: Text(
                      entry.ipAddr ?? 'IP Ban #${entry.id}',
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      '${entry.reason}\n'
                      'By ${entry.creatorName ?? 'Admin #${entry.creatorId}'}'
                      '${entry.createdAt != null ? ' • ${_formatStaffDate(entry.createdAt!)}' : ''}',
                    ),
                    trailing: IconButton(
                      key: ValueKey('admin_ip_ban_delete_${entry.id}'),
                      tooltip: 'Delete IP ban',
                      onPressed: () => _deleteIpBan(entry),
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        color: colors.error,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: ListingBottomSearchDock(
            controller: _ipSearchCtrl,
            searchBarKey: const ValueKey('admin_ip_ban_search_field'),
            hintText: 'Filter by IP / CIDR…',
            onSubmitted: (_) => _loadPage(1),
            pager: ListingPagerBar(
              page: _page,
              canGoPrevious: _page > 1 && !_isLoading,
              canGoNext: _hasNextPage && !_isLoading,
              isLoading: _isLoading,
              onPrevious: () => _loadPage(_page - 1),
              onNext: () => _loadPage(_page + 1),
              onJumpToPage: _loadPage,
            ),
            createButton: ListingCreateButton(
              key: const ValueKey('admin_ip_ban_add_button'),
              label: 'Add IP Ban',
              onPressed: _createIpBan,
            ),
            trailingActions: [
              IconButton(
                tooltip: 'Refresh IP bans',
                onPressed: _isLoading ? null : () => _loadPage(_page),
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// --- Admin Tab 2: Email Blacklists ---

class _AdminEmailBlacklistsTab extends StatefulWidget {
  const _AdminEmailBlacklistsTab({
    required this.accountRepository,
    required this.apiClient,
    this.isPreviewMode = false,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final bool isPreviewMode;

  @override
  State<_AdminEmailBlacklistsTab> createState() =>
      _AdminEmailBlacklistsTabState();
}

class _AdminEmailBlacklistsTabState extends State<_AdminEmailBlacklistsTab>
    with AutomaticKeepAliveClientMixin {
  CancelToken? _cancelToken;
  final _domainCtrl = TextEditingController();
  List<EmailBlacklistEntry> _items = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;

  static const int _pageSize = 40;

  StaffModerationApi get _staffApi => StaffModerationApi(widget.apiClient);

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _domainCtrl.dispose();
    super.dispose();
  }

  void _handleAccountChanged() => _loadPage(1);

  Future<void> _loadPage(int page) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final fetched = await _staffApi.fetchEmailBlacklists(
        account: account,
        domain: _domainCtrl.text.trim().isEmpty
            ? null
            : _domainCtrl.text.trim(),
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _items = fetched;
        _page = page;
        _hasNextPage = fetched.length >= _pageSize;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Admin',
          isPreviewMode: widget.isPreviewMode,
        );
        _isLoading = false;
      });
    }
  }

  Future<void> _createEntry() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    var saving = false;

    final created = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => DialogControllerScope(
        initialTexts: const ['', ''],
        builder: (context, controllers, setDialogState) {
          final domainCtrl = controllers[0];
          final reasonCtrl = controllers[1];
          return ExpressiveDialog(
            icon: Icons.alternate_email_rounded,
            isDestructive: true,
            title: 'Blacklist Email Domain',
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  key: const ValueKey('admin_email_blacklist_domain_field'),
                  controller: domainCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Domain (e.g. disposable.example)',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('admin_email_blacklist_reason_field'),
                  controller: reasonCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Reason',
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: saving
                    ? null
                    : () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        if (domainCtrl.text.trim().isEmpty ||
                            reasonCtrl.text.trim().isEmpty) {
                          return;
                        }
                        setDialogState(() => saving = true);
                        try {
                          await _staffApi.createEmailBlacklist(
                            account: account,
                            domain: domainCtrl.text.trim(),
                            reason: reasonCtrl.text.trim(),
                          );
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop(true);
                          }
                        } catch (error) {
                          if (context.mounted) {
                            _showStaffSnack(context, _errorText(error));
                          }
                          if (dialogContext.mounted) {
                            setDialogState(() => saving = false);
                          }
                        }
                      },
                child: const Text('Blacklist'),
              ),
            ],
          );
        },
      ),
    );
    if (created == true && mounted) {
      _showStaffSnack(context, 'Email domain blacklisted.');
      await _loadPage(_page);
    }
  }

  Future<void> _deleteEntry(EmailBlacklistEntry entry) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    final ok = await _confirmStaffAction(
      context,
      title: 'Remove "${entry.domain}"?',
      message: 'Deletes this domain from the email blacklist.',
      confirmLabel: 'Delete',
      isDestructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await _staffApi.deleteEmailBlacklist(
        account: account,
        blacklistId: entry.id,
      );
      if (mounted) {
        _showStaffSnack(context, 'Deleted email blacklist #${entry.id}.');
        await _loadPage(_page);
      }
    } catch (error) {
      if (mounted) {
        _showStaffSnack(
          context,
          _errorText(
            error,
            requiredRole: 'Admin',
            isPreviewMode: widget.isPreviewMode,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colors = Theme.of(context).colorScheme;
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
      hasFilterStrip: false,
    );

    return Stack(
      children: [
        ListingStateBody(
          isLoading: _isLoading,
          isEmpty: _items.isEmpty,
          error: _error,
          emptyLabel: 'No blacklisted email domains found.',
          onRetry: () => _loadPage(_page),
          child: RefreshIndicator(
            onRefresh: () => _loadPage(_page),
            child: ListView.separated(
              padding: EdgeInsets.fromLTRB(12, 12, 12, bottomClearance),
              itemCount: _items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final entry = _items[index];
                return Card(
                  elevation: 0,
                  color: colors.surfaceContainerLow,
                  child: ListTile(
                    title: Text(
                      entry.domain,
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      '${entry.reason} • Admin #${entry.creatorId}',
                    ),
                    trailing: IconButton(
                      tooltip: 'Delete entry',
                      onPressed: () => _deleteEntry(entry),
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        color: colors.error,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: ListingBottomSearchDock(
            controller: _domainCtrl,
            searchBarKey: const ValueKey('admin_email_blacklist_search_field'),
            hintText: 'Filter by email domain…',
            onSubmitted: (_) => _loadPage(1),
            pager: ListingPagerBar(
              page: _page,
              canGoPrevious: _page > 1 && !_isLoading,
              canGoNext: _hasNextPage && !_isLoading,
              isLoading: _isLoading,
              onPrevious: () => _loadPage(_page - 1),
              onNext: () => _loadPage(_page + 1),
              onJumpToPage: _loadPage,
            ),
            createButton: ListingCreateButton(
              key: const ValueKey('admin_email_blacklist_add_button'),
              label: 'Add Email Blacklist',
              onPressed: _createEntry,
            ),
            trailingActions: [
              IconButton(
                tooltip: 'Refresh email blacklists',
                onPressed: _isLoading ? null : () => _loadPage(_page),
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// --- Admin Tab 3: Search Trends Admin ---

class _AdminSearchTrendsTab extends StatefulWidget {
  const _AdminSearchTrendsTab({
    required this.accountRepository,
    required this.apiClient,
    this.isPreviewMode = false,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final bool isPreviewMode;

  @override
  State<_AdminSearchTrendsTab> createState() => _AdminSearchTrendsTabState();
}

class _AdminSearchTrendsTabState extends State<_AdminSearchTrendsTab>
    with AutomaticKeepAliveClientMixin {
  bool _showBlacklist = false;
  List<SearchTrendHourlyEntry> _hourlies = const [];
  List<SearchTrendBlacklistEntry> _blacklists = const [];
  bool _loadingHourlies = true;
  bool _loadingBlacklists = true;
  bool _busyAction = false;
  String? _hourliesError;
  String? _blacklistsError;

  StaffModerationApi get _staffApi => StaffModerationApi(widget.apiClient);

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    widget.accountRepository.addListener(_handleAccountChanged);
    _load();
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    super.dispose();
  }

  void _handleAccountChanged() => _load();

  Future<void> _load() async {
    await Future.wait([_loadHourlies(), _loadBlacklists()]);
  }

  int _hourliesGen = 0;
  int _blacklistsGen = 0;

  Future<void> _loadHourlies() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    final gen = ++_hourliesGen;
    setState(() {
      _loadingHourlies = true;
      _hourliesError = null;
    });
    try {
      final fetched = await _staffApi.fetchSearchTrendHourlies(
        account: account,
      );
      if (!mounted || gen != _hourliesGen) return;
      setState(() {
        _hourlies = fetched;
        _loadingHourlies = false;
      });
    } catch (error) {
      if (!mounted || gen != _hourliesGen) return;
      setState(() {
        _hourliesError = _errorText(
          error,
          requiredRole: 'Admin',
          isPreviewMode: widget.isPreviewMode,
        );
        _loadingHourlies = false;
      });
    }
  }

  Future<void> _loadBlacklists() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    final gen = ++_blacklistsGen;
    setState(() {
      _loadingBlacklists = true;
      _blacklistsError = null;
    });
    try {
      final fetched = await _staffApi.fetchSearchTrendBlacklists(
        account: account,
      );
      if (!mounted || gen != _blacklistsGen) return;
      setState(() {
        _blacklists = fetched;
        _loadingBlacklists = false;
      });
    } catch (error) {
      if (!mounted || gen != _blacklistsGen) return;
      setState(() {
        _blacklistsError = _errorText(
          error,
          requiredRole: 'Admin',
          isPreviewMode: widget.isPreviewMode,
        );
        _loadingBlacklists = false;
      });
    }
  }

  Future<void> _clearCache() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    setState(() => _busyAction = true);
    try {
      final message = await _staffApi.clearSearchTrendsCache(account: account);
      if (mounted) _showStaffSnack(context, message);
    } catch (error) {
      if (mounted) _showStaffSnack(context, _errorText(error));
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _openSettingsDialog() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    var enabled = true;
    var displayed = true;
    var saving = false;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => DialogControllerScope(
        initialTexts: const ['', '', ''],
        builder: (context, controllers, setDialogState) {
          final minTodayCtrl = controllers[0];
          final minDeltaCtrl = controllers[1];
          final minRatioCtrl = controllers[2];
          return ExpressiveDialog(
            icon: Icons.settings_rounded,
            title: 'Search Trends Settings',
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: enabled,
                  title: const Text('Trends enabled'),
                  onChanged: (v) => setDialogState(() => enabled = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: displayed,
                  title: const Text('Trends displayed publicly'),
                  onChanged: (v) => setDialogState(() => displayed = v),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: minTodayCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Min today count (optional)',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: minDeltaCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Min delta (optional)',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: minRatioCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Min ratio (optional)',
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: saving
                    ? null
                    : () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const ValueKey('admin_trends_settings_save'),
                onPressed: saving
                    ? null
                    : () async {
                        setDialogState(() => saving = true);
                        try {
                          final msg = await _staffApi.updateSearchTrendsSettings(
                            account: account,
                            trendsEnabled: enabled,
                            trendsDisplayed: displayed,
                            trendsMinToday: int.tryParse(
                              minTodayCtrl.text.trim(),
                            ),
                            trendsMinDelta: int.tryParse(
                              minDeltaCtrl.text.trim(),
                            ),
                            trendsMinRatio: double.tryParse(
                              minRatioCtrl.text.trim(),
                            ),
                          );
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop();
                          }
                          if (context.mounted) _showStaffSnack(context, msg);
                        } catch (error) {
                          if (context.mounted) {
                            _showStaffSnack(context, _errorText(error));
                          }
                          if (dialogContext.mounted) {
                            setDialogState(() => saving = false);
                          }
                        }
                      },
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _addTrendBlacklist() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    var saving = false;

    final created = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => DialogControllerScope(
        initialTexts: const ['', ''],
        builder: (context, controllers, setDialogState) {
          final tagCtrl = controllers[0];
          final reasonCtrl = controllers[1];
          return ExpressiveDialog(
            icon: Icons.playlist_remove_rounded,
            title: 'Add Trend Blacklist',
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  key: const ValueKey('admin_trend_blacklist_tag_field'),
                  controller: tagCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Tag',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('admin_trend_blacklist_reason_field'),
                  controller: reasonCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Reason',
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: saving
                    ? null
                    : () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        if (tagCtrl.text.trim().isEmpty ||
                            reasonCtrl.text.trim().isEmpty) {
                          return;
                        }
                        setDialogState(() => saving = true);
                        try {
                          await _staffApi.createSearchTrendBlacklist(
                            account: account,
                            tag: tagCtrl.text.trim(),
                            reason: reasonCtrl.text.trim(),
                          );
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop(true);
                          }
                        } catch (error) {
                          if (context.mounted) {
                            _showStaffSnack(context, _errorText(error));
                          }
                          if (dialogContext.mounted) {
                            setDialogState(() => saving = false);
                          }
                        }
                      },
                child: const Text('Add'),
              ),
            ],
          );
        },
      ),
    );
    if (created == true && mounted) {
      _showStaffSnack(context, 'Added search trend blacklist.');
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colors = Theme.of(context).colorScheme;
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: false,
      hasTopRow: true,
    );
    final isLoadingActive = _showBlacklist
        ? _loadingBlacklists
        : _loadingHourlies;
    final activeError = _showBlacklist ? _blacklistsError : _hourliesError;
    final activeReload = _showBlacklist ? _loadBlacklists : _loadHourlies;

    return Column(
      children: [
        ListingTopFilterBar(
          child: ListingFilterChipStrip.chips(
            chips: [
              ChoiceChip(
                key: const ValueKey('admin_trends_hourly_chip'),
                label: Text('Hourly (${_hourlies.length})'),
                selected: !_showBlacklist,
                onSelected: (_) => setState(() => _showBlacklist = false),
              ),
              ChoiceChip(
                key: const ValueKey('admin_trends_blacklist_chip'),
                label: Text('Blacklist (${_blacklists.length})'),
                selected: _showBlacklist,
                onSelected: (_) => setState(() => _showBlacklist = true),
              ),
            ],
          ),
        ),
        Expanded(
          child: Stack(
            children: [
              ListingStateBody(
                isLoading: isLoadingActive,
                isEmpty:
                    _showBlacklist ? _blacklists.isEmpty : _hourlies.isEmpty,
                error: activeError,
                emptyLabel: _showBlacklist
                    ? 'No blacklisted trend tags.'
                    : 'No hourly search trend buckets.',
                onRetry: activeReload,
                child: RefreshIndicator(
                  onRefresh: activeReload,
                  child: _showBlacklist
                      ? ListView.separated(
                          padding: EdgeInsets.fromLTRB(
                            12,
                            12,
                            12,
                            bottomClearance,
                          ),
                          itemCount: _blacklists.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final entry = _blacklists[index];
                            return Card(
                              elevation: 0,
                              color: colors.surfaceContainerLow,
                              child: ListTile(
                                title: Text(
                                  entry.tag,
                                  style: Theme.of(context).textTheme.bodyLarge
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                subtitle: Text(entry.reason),
                                trailing: IconButton(
                                  tooltip: 'Delete trend blacklist',
                                  onPressed: () async {
                                    final account =
                                        widget.accountRepository.activeAccount;
                                    if (account == null) return;
                                    try {
                                      await _staffApi
                                          .deleteSearchTrendBlacklist(
                                            account: account,
                                            blacklistId: entry.id,
                                          );
                                      if (mounted) await _loadBlacklists();
                                    } catch (error) {
                                      if (context.mounted) {
                                        _showStaffSnack(
                                          context,
                                          _errorText(
                                            error,
                                            requiredRole: 'Admin',
                                            isPreviewMode: widget.isPreviewMode,
                                          ),
                                        );
                                      }
                                    }
                                  },
                                  icon: Icon(
                                    Icons.delete_outline_rounded,
                                    color: colors.error,
                                  ),
                                ),
                              ),
                            );
                          },
                        )
                      : ListView.separated(
                          padding: EdgeInsets.fromLTRB(
                            12,
                            12,
                            12,
                            bottomClearance,
                          ),
                          itemCount: _hourlies.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final entry = _hourlies[index];
                            return Card(
                              elevation: 0,
                              color: colors.surfaceContainerLow,
                              child: ListTile(
                                title: Text(
                                  entry.tag,
                                  style: Theme.of(context).textTheme.bodyLarge
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                subtitle: Text(
                                  '${entry.hour != null ? _formatStaffDate(entry.hour!) : 'Current hour'}'
                                  ' • ${entry.processed ? 'Processed' : 'Pending'}',
                                ),
                                trailing: AppStatusPill(
                                  label: '${entry.count} hits',
                                  tone: AppStatusTone.primary,
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: ListingFloatingBottomActions(
                  createButton: _showBlacklist
                      ? ListingCreateButton(
                          key: const ValueKey(
                            'admin_trends_add_blacklist_button',
                          ),
                          label: 'Blacklist Tag',
                          onPressed: _addTrendBlacklist,
                        )
                      : null,
                  actions: [
                    IconButton(
                      key: const ValueKey('admin_trends_clear_cache_button'),
                      tooltip: 'Clear Cache',
                      onPressed: _busyAction ? null : _clearCache,
                      icon: const Icon(Icons.cleaning_services_rounded),
                    ),
                    IconButton(
                      key: const ValueKey('admin_trends_settings_button'),
                      tooltip: 'Search Trends Settings',
                      onPressed: _busyAction ? null : _openSettingsDialog,
                      icon: const Icon(Icons.settings_rounded),
                    ),
                    IconButton(
                      tooltip: 'Refresh trends',
                      onPressed: isLoadingActive ? null : activeReload,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// --- Admin Tab 4: Exception Logs ---

class _AdminExceptionLogsTab extends StatefulWidget {
  const _AdminExceptionLogsTab({
    required this.accountRepository,
    required this.apiClient,
    this.isPreviewMode = false,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final bool isPreviewMode;

  @override
  State<_AdminExceptionLogsTab> createState() => _AdminExceptionLogsTabState();
}

class _AdminExceptionLogsTabState extends State<_AdminExceptionLogsTab>
    with AutomaticKeepAliveClientMixin {
  CancelToken? _cancelToken;
  final _codeCtrl = TextEditingController();
  final _classCtrl = TextEditingController();
  final _userCtrl = TextEditingController();
  List<ExceptionLogEntry> _logs = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;

  static const int _pageSize = 40;

  StaffModerationApi get _staffApi => StaffModerationApi(widget.apiClient);

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _codeCtrl.dispose();
    _classCtrl.dispose();
    _userCtrl.dispose();
    super.dispose();
  }

  void _handleAccountChanged() => _loadPage(1);

  Future<void> _loadPage(int page) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final fetched = await _staffApi.fetchExceptionLogs(
        account: account,
        code: _codeCtrl.text.trim().isEmpty ? null : _codeCtrl.text.trim(),
        className: _classCtrl.text.trim().isEmpty
            ? null
            : _classCtrl.text.trim(),
        userName: _userCtrl.text.trim().isEmpty ? null : _userCtrl.text.trim(),
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _logs = fetched;
        _page = page;
        _hasNextPage = fetched.length >= _pageSize;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Admin',
          isPreviewMode: widget.isPreviewMode,
        );
        _isLoading = false;
      });
    }
  }

  Future<void> _openFilterSheet() async {
    final result = await showAdaptiveModalSheet<({String cls, String user})>(
      context: context,
      bottomSheetHeightFactor: null,
      builder: (sheetContext) => DialogControllerScope(
        initialTexts: [_classCtrl.text, _userCtrl.text],
        builder: (context, controllers, _) {
          final classCtrl = controllers[0];
          final userCtrl = controllers[1];
          return SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ExpressiveHeaderBar(
                  icon: Icons.tune_rounded,
                  title: 'Filter Exception Logs',
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        key: const ValueKey('admin_exception_class_field'),
                        controller: classCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Exception Class',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        key: const ValueKey('admin_exception_user_field'),
                        controller: userCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Username',
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: () => Navigator.of(
                              sheetContext,
                            ).pop((cls: '', user: '')),
                            child: const Text('Clear'),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: () => Navigator.of(sheetContext).pop((
                              cls: classCtrl.text.trim(),
                              user: userCtrl.text.trim(),
                            )),
                            child: const Text('Apply'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _classCtrl.text = result.cls;
      _userCtrl.text = result.user;
    });
    await _loadPage(1);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colors = Theme.of(context).colorScheme;
    final hasExtraFilter =
        _classCtrl.text.trim().isNotEmpty || _userCtrl.text.trim().isNotEmpty;
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
    );

    return Column(
      children: [
        if (hasExtraFilter)
          ListingTopFilterBar(
            child: ListingFilterChipStrip.chips(
              chips: [
                if (_classCtrl.text.trim().isNotEmpty)
                  InputChip(
                    label: Text('Class: ${_classCtrl.text.trim()}'),
                    onPressed: _openFilterSheet,
                    onDeleted: () {
                      setState(() => _classCtrl.clear());
                      _loadPage(1);
                    },
                  ),
                if (_userCtrl.text.trim().isNotEmpty)
                  InputChip(
                    label: Text('User: ${_userCtrl.text.trim()}'),
                    onPressed: _openFilterSheet,
                    onDeleted: () {
                      setState(() => _userCtrl.clear());
                      _loadPage(1);
                    },
                  ),
              ],
            ),
          ),
        Expanded(
          child: Stack(
            children: [
              ListingStateBody(
                isLoading: _isLoading,
                isEmpty: _logs.isEmpty,
                error: _error,
                emptyLabel: 'No exception logs match these filters.',
                onRetry: () => _loadPage(_page),
                child: RefreshIndicator(
                  onRefresh: () => _loadPage(_page),
                  child: ListView.separated(
                    padding: EdgeInsets.fromLTRB(12, 12, 12, bottomClearance),
                    itemCount: _logs.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final log = _logs[index];
                      return Card(
                        key: ValueKey('admin_exception_card_${log.id}'),
                        elevation: 0,
                        color: colors.surfaceContainerLow,
                        child: ExpansionTile(
                          key: ValueKey('admin_exception_expand_${log.id}'),
                          title: Text(
                            log.className.isNotEmpty
                                ? log.className
                                : 'Exception #${log.id}',
                            style: Theme.of(context).textTheme.bodyLarge
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            '${log.message}\n'
                            'Code: ${log.code.isEmpty ? '—' : log.code}'
                            '${log.userId != null ? ' • User #${log.userId}' : ''}'
                            '${log.createdAt != null ? ' • ${_formatStaffDate(log.createdAt!)}' : ''}',
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                          childrenPadding: const EdgeInsets.fromLTRB(
                            16,
                            0,
                            16,
                            16,
                          ),
                          children: [
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: colors.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: SelectableText(
                                log.trace.isEmpty
                                    ? '(No stack trace)'
                                    : log.trace,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(fontFamily: 'monospace'),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: ListingBottomSearchDock(
                  controller: _codeCtrl,
                  searchBarKey: const ValueKey('admin_exception_code_field'),
                  hintText: 'Search exception UUID / code…',
                  onSubmitted: (_) => _loadPage(1),
                  pager: ListingPagerBar(
                    page: _page,
                    canGoPrevious: _page > 1 && !_isLoading,
                    canGoNext: _hasNextPage && !_isLoading,
                    isLoading: _isLoading,
                    onPrevious: () => _loadPage(_page - 1),
                    onNext: () => _loadPage(_page + 1),
                    onJumpToPage: _loadPage,
                  ),
                  trailingActions: [
                    IconButton(
                      key: const ValueKey('admin_exception_filter_button'),
                      tooltip: 'Filter by class or user',
                      onPressed: _openFilterSheet,
                      icon: Icon(
                        hasExtraFilter
                            ? Icons.tune_rounded
                            : Icons.tune_outlined,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Refresh exception logs',
                      onPressed: _isLoading ? null : () => _loadPage(_page),
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// --- Admin Tab 5: Staff IP Addrs & Alt List ---

class _AdminIpAndAltListTab extends StatefulWidget {
  const _AdminIpAndAltListTab({
    required this.accountRepository,
    required this.apiClient,
    this.isPreviewMode = false,
    this.onOpenUser,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final bool isPreviewMode;
  final void Function(String idOrName)? onOpenUser;

  @override
  State<_AdminIpAndAltListTab> createState() => _AdminIpAndAltListTabState();
}

class _AdminIpAndAltListTabState extends State<_AdminIpAndAltListTab>
    with AutomaticKeepAliveClientMixin {
  final _searchCtrl = TextEditingController();
  final _userNameCtrl = TextEditingController();
  final _ipAddrCtrl = TextEditingController();
  bool _withHistory = false;
  bool _addIpMask = false;

  List<StaffIpAddrResult> _ipResults = const [];
  List<AltListGroup> _altGroups = const [];
  bool _loadingIps = false;
  bool _loadingAlts = true;
  String? _error;
  String? _altError;

  StaffModerationApi get _staffApi => StaffModerationApi(widget.apiClient);

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadAltList();
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _searchCtrl.dispose();
    _userNameCtrl.dispose();
    _ipAddrCtrl.dispose();
    super.dispose();
  }

  void _handleAccountChanged() => _loadAltList();

  static final RegExp _ipLikePattern = RegExp(r'^[0-9a-fA-F:./]+$');

  void _applySmartLookup(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      _userNameCtrl.clear();
      _ipAddrCtrl.clear();
      return;
    }
    if ((trimmed.contains('.') || trimmed.contains(':')) &&
        _ipLikePattern.hasMatch(trimmed)) {
      _ipAddrCtrl.text = trimmed;
      _userNameCtrl.clear();
    } else {
      _userNameCtrl.text = trimmed;
      _ipAddrCtrl.clear();
    }
    _lookupIps();
  }

  Future<void> _openLookupFilterSheet() async {
    final result = await showAdaptiveModalSheet<({String user, String ip})>(
      context: context,
      bottomSheetHeightFactor: null,
      builder: (sheetContext) => DialogControllerScope(
        initialTexts: [_userNameCtrl.text, _ipAddrCtrl.text],
        builder: (context, controllers, _) {
          final userCtrl = controllers[0];
          final ipCtrl = controllers[1];
          return SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ExpressiveHeaderBar(
                  icon: Icons.router_rounded,
                  title: 'Staff IP Address Lookup',
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: userCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Username',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: ipCtrl,
                        decoration: const InputDecoration(
                          labelText: 'IP Address / CIDR',
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: () => Navigator.of(
                              sheetContext,
                            ).pop((user: '', ip: '')),
                            child: const Text('Clear'),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: () => Navigator.of(sheetContext).pop((
                              user: userCtrl.text.trim(),
                              ip: ipCtrl.text.trim(),
                            )),
                            child: const Text('Lookup'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _userNameCtrl.text = result.user;
      _ipAddrCtrl.text = result.ip;
      _searchCtrl.text = result.user.isNotEmpty ? result.user : result.ip;
    });
    if (result.user.isNotEmpty || result.ip.isNotEmpty) {
      await _lookupIps();
    }
  }

  int _ipsGen = 0;
  int _altsGen = 0;

  Future<void> _lookupIps() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    final gen = ++_ipsGen;
    setState(() {
      _loadingIps = true;
      _error = null;
    });
    try {
      final results = await _staffApi.fetchStaffIpAddrs(
        account: account,
        userName: _userNameCtrl.text.trim().isEmpty
            ? null
            : _userNameCtrl.text.trim(),
        ipAddr: _ipAddrCtrl.text.trim().isEmpty
            ? null
            : _ipAddrCtrl.text.trim(),
        withHistory: _withHistory ? true : null,
        addIpMask: _addIpMask ? true : null,
      );
      if (!mounted || gen != _ipsGen) return;
      setState(() {
        _ipResults = results;
        _loadingIps = false;
      });
    } catch (error) {
      if (!mounted || gen != _ipsGen) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Admin',
          isPreviewMode: widget.isPreviewMode,
        );
        _loadingIps = false;
      });
    }
  }

  Future<void> _loadAltList() async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    final gen = ++_altsGen;
    setState(() {
      _loadingAlts = true;
      _altError = null;
    });
    try {
      final groups = await _staffApi.fetchAltList(account: account);
      if (!mounted || gen != _altsGen) return;
      setState(() {
        _altGroups = groups;
        _loadingAlts = false;
      });
    } catch (error) {
      if (!mounted || gen != _altsGen) return;
      setState(() {
        _altError = _errorText(
          error,
          requiredRole: 'Admin',
          isPreviewMode: widget.isPreviewMode,
        );
        _loadingAlts = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colors = Theme.of(context).colorScheme;
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: false,
    );

    return Column(
      children: [
        ListingTopFilterBar(
          child: ListingFilterChipStrip.chips(
            chips: [
              FilterChip(
                label: const Text('With history'),
                selected: _withHistory,
                onSelected: (v) => setState(() => _withHistory = v),
              ),
              FilterChip(
                label: const Text('Add IP mask'),
                selected: _addIpMask,
                onSelected: (v) => setState(() => _addIpMask = v),
              ),
            ],
          ),
        ),
        Expanded(
          child: Stack(
            children: [
              RefreshIndicator(
                onRefresh: () async {
                  await _loadAltList();
                  if (_userNameCtrl.text.trim().isNotEmpty ||
                      _ipAddrCtrl.text.trim().isNotEmpty) {
                    await _lookupIps();
                  }
                },
                child: ListView(
                  padding: EdgeInsets.fromLTRB(12, 12, 12, bottomClearance),
                  children: [
                    const AppSectionHeader(
                      icon: Icons.router_rounded,
                      title: 'Staff IP Address Lookup',
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 8),
                      Text(_error!, style: TextStyle(color: colors.error)),
                    ],
                    if (_loadingIps)
                      const Padding(
                        padding: EdgeInsets.all(12),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (_ipResults.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      for (final res in _ipResults)
                        Card(
                          elevation: 0,
                          color: colors.surfaceContainerLow,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (res.ipAddrs.isNotEmpty)
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      for (final ip in res.ipAddrs)
                                        AppStatusPill(
                                          label: ip,
                                          tone: AppStatusTone.neutral,
                                        ),
                                    ],
                                  ),
                                for (final sum in res.sums.entries)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: Text(
                                      '${sum.key}: ${sum.value.entries.map((e) => '${e.key} (${e.value})').join(', ')}',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(fontFamily: 'monospace'),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                    ] else
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          'Search a username or IP address below to inspect IP activity.',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ),
                    const SizedBox(height: 24),
                    const AppSectionHeader(
                      icon: Icons.hub_rounded,
                      title: 'Site-wide Alt List Clusters',
                    ),
                    const SizedBox(height: 8),
                    if (_loadingAlts)
                      const Center(child: CircularProgressIndicator())
                    else if (_altError != null)
                      KeyedSubtree(
                        key: const ValueKey('admin_alt_list_error_card'),
                        child: ExpressiveBannerCard(
                          tone: ExpressiveBannerTone.error,
                          message: _altError!,
                          action: FilledButton.tonal(
                            onPressed: _loadAltList,
                            child: const Text('Retry'),
                          ),
                        ),
                      )
                    else if (_altGroups.isEmpty)
                      const Text('No alt clusters returned.')
                    else
                      for (var i = 0; i < _altGroups.length; i++)
                        Card(
                          elevation: 0,
                          color: colors.surfaceContainerLow,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Cluster #${i + 1} (${_altGroups[i].userIds.length} accounts)',
                                  style: Theme.of(context).textTheme.labelLarge
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    for (final uid in _altGroups[i].userIds)
                                      ActionChip(
                                        label: Text('User #$uid'),
                                        onPressed: widget.onOpenUser != null
                                            ? () => widget.onOpenUser!('$uid')
                                            : null,
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                  ],
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: ListingBottomSearchDock(
                  controller: _searchCtrl,
                  searchBarKey: const ValueKey('admin_ip_lookup_search_field'),
                  hintText: 'Lookup username or IP address…',
                  onSubmitted: _applySmartLookup,
                  trailingActions: [
                    IconButton(
                      tooltip: 'Lookup by username & IP',
                      onPressed: _openLookupFilterSheet,
                      icon: const Icon(Icons.tune_rounded),
                    ),
                    IconButton(
                      tooltip: 'Refresh alt clusters',
                      onPressed: _loadingAlts ? null : _loadAltList,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// --- Admin Tab 6: News Updates CRUD ---

class _AdminNewsUpdatesTab extends StatefulWidget {
  const _AdminNewsUpdatesTab({
    required this.accountRepository,
    required this.apiClient,
    this.isPreviewMode = false,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final bool isPreviewMode;

  @override
  State<_AdminNewsUpdatesTab> createState() => _AdminNewsUpdatesTabState();
}

class _AdminNewsUpdatesTabState extends State<_AdminNewsUpdatesTab>
    with AutomaticKeepAliveClientMixin {
  List<NewsUpdateItem> _news = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;

  static const int _pageSize = 25;

  TicketsNewsMascotsApi get _newsApi => TicketsNewsMascotsApi(widget.apiClient);
  StaffModerationApi get _staffApi => StaffModerationApi(widget.apiClient);

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    super.dispose();
  }

  int _loadGen = 0;

  void _handleAccountChanged() => _loadPage(1);

  Future<void> _loadPage(int page) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    final gen = ++_loadGen;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final fetched = await _newsApi.fetchNewsUpdates(
        account: account,
        page: page,
        limit: _pageSize,
      );
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _news = fetched;
        _page = page;
        _hasNextPage = fetched.length >= _pageSize;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Admin',
          isPreviewMode: widget.isPreviewMode,
        );
        _isLoading = false;
      });
    }
  }

  Future<void> _openEditor({NewsUpdateItem? existing}) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    var saving = false;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => DialogControllerScope(
        initialTexts: [existing?.message ?? ''],
        builder: (context, controllers, setDialogState) {
          final ctrl = controllers[0];
          return ExpressiveDialog(
            icon: Icons.campaign_rounded,
            title: existing == null
                ? 'New Site Announcement'
                : 'Edit News #${existing.id}',
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: DTextComposerField(
                controller: ctrl,
                labelText: 'Announcement (DText)',
                minLines: 4,
                maxLines: 8,
                apiClient: widget.apiClient,
                account: account,
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving
                    ? null
                    : () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const ValueKey('admin_news_save_button'),
                onPressed: saving
                    ? null
                    : () async {
                        if (ctrl.text.trim().isEmpty) return;
                        setDialogState(() => saving = true);
                        try {
                          final resolvedMessage = resolveDTextForSubmit(
                            ctrl.text.trim(),
                          ).dtext.trim();
                          if (existing == null) {
                            await _staffApi.createNewsUpdate(
                              account: account,
                              message: resolvedMessage,
                            );
                          } else {
                            await _staffApi.updateNewsUpdate(
                              account: account,
                              newsId: existing.id,
                              message: resolvedMessage,
                            );
                          }
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop(true);
                          }
                        } catch (error) {
                          if (context.mounted) {
                            _showStaffSnack(context, _errorText(error));
                          }
                          if (dialogContext.mounted) {
                            setDialogState(() => saving = false);
                          }
                        }
                      },
                child: Text(existing == null ? 'Publish' : 'Save'),
              ),
            ],
          );
        },
      ),
    );
    if (saved == true && mounted) {
      _showStaffSnack(
        context,
        existing == null ? 'News update published.' : 'News update saved.',
      );
      await _loadPage(_page);
    }
  }

  Future<void> _deleteNews(NewsUpdateItem item) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    final ok = await _confirmStaffAction(
      context,
      title: 'Delete News Update #${item.id}?',
      message: 'Permanently deletes this site announcement.',
      confirmLabel: 'Delete',
      isDestructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await _staffApi.deleteNewsUpdate(account: account, newsId: item.id);
      if (mounted) {
        _showStaffSnack(context, 'Deleted news update #${item.id}.');
        await _loadPage(_page);
      }
    } catch (error) {
      if (mounted) {
        _showStaffSnack(
          context,
          _errorText(
            error,
            requiredRole: 'Admin',
            isPreviewMode: widget.isPreviewMode,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colors = Theme.of(context).colorScheme;
    final host =
        widget.accountRepository.activeAccount?.host ?? 'https://e621.net';
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: false,
      hasTopRow: true,
      hasFilterStrip: false,
    );

    return Stack(
      children: [
        ListingStateBody(
          isLoading: _isLoading,
          isEmpty: _news.isEmpty,
          error: _error,
          emptyLabel: 'No site news updates found.',
          onRetry: () => _loadPage(_page),
          child: RefreshIndicator(
            onRefresh: () => _loadPage(_page),
            child: ListView.separated(
              padding: EdgeInsets.fromLTRB(12, 12, 12, bottomClearance),
              itemCount: _news.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final item = _news[index];
                return Card(
                  elevation: 0,
                  color: colors.surfaceContainerLow,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'News #${item.id} • '
                                '${item.creatorName ?? 'Admin #${item.creatorId}'}'
                                '${item.createdAt != null ? ' • ${_formatStaffDate(item.createdAt!)}' : ''}',
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(color: colors.onSurfaceVariant),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Edit news',
                              onPressed: () => _openEditor(existing: item),
                              icon: const Icon(Icons.edit_rounded),
                            ),
                            IconButton(
                              tooltip: 'Delete news',
                              onPressed: () => _deleteNews(item),
                              icon: Icon(
                                Icons.delete_outline_rounded,
                                color: colors.error,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        DTextView(text: item.message, baseHost: host),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: ListingFloatingBottomActions(
            pager: ListingPagerBar(
              page: _page,
              canGoPrevious: _page > 1 && !_isLoading,
              canGoNext: _hasNextPage && !_isLoading,
              isLoading: _isLoading,
              onPrevious: () => _loadPage(_page - 1),
              onNext: () => _loadPage(_page + 1),
              onJumpToPage: _loadPage,
            ),
            createButton: ListingCreateButton(
              key: const ValueKey('admin_news_create_button'),
              label: 'Post News Update',
              onPressed: () => _openEditor(),
            ),
            actions: [
              IconButton(
                tooltip: 'Refresh news updates',
                onPressed: _isLoading ? null : () => _loadPage(_page),
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// =============================================================================
// 12. AUTOMOD DMAILS VIEWER (Staff+)
// =============================================================================

class _AutomodDmailsScreen extends StatefulWidget {
  const _AutomodDmailsScreen({
    required this.accountRepository,
    required this.apiClient,
    this.isPreviewMode = false,
    this.onOpenAccountSwitcher,
  });

  final AccountRepository accountRepository;
  final E621ApiClient apiClient;
  final bool isPreviewMode;
  final VoidCallback? onOpenAccountSwitcher;

  @override
  State<_AutomodDmailsScreen> createState() => _AutomodDmailsScreenState();
}

class _AutomodDmailsScreenState extends State<_AutomodDmailsScreen> {
  CancelToken? _cancelToken;
  final _titleController = TextEditingController();
  final _toNameController = TextEditingController();
  final _messageController = TextEditingController();
  List<DMailItem> _items = const [];
  bool _isLoading = true;
  String? _error;
  int _page = 1;
  bool _hasNextPage = false;

  static const int _pageSize = 40;

  StaffModerationApi get _staffApi => StaffModerationApi(widget.apiClient);

  @override
  void initState() {
    super.initState();
    widget.accountRepository.addListener(_handleAccountChanged);
    _loadPage(1);
  }

  @override
  void dispose() {
    widget.accountRepository.removeListener(_handleAccountChanged);
    _cancelToken?.cancel('Disposed');
    _titleController.dispose();
    _toNameController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  void _handleAccountChanged() => _loadPage(1);

  Future<void> _loadPage(int page) async {
    final account = widget.accountRepository.activeAccount;
    if (account == null || account.isAnonymous) return;
    _cancelToken?.cancel('Reload');
    final token = CancelToken();
    _cancelToken = token;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final fetched = await _staffApi.fetchAutomodDmails(
        account: account,
        titleMatches: _titleController.text.trim().isEmpty
            ? null
            : _titleController.text.trim(),
        toName: _toNameController.text.trim().isEmpty
            ? null
            : _toNameController.text.trim(),
        messageMatches: _messageController.text.trim().isEmpty
            ? null
            : _messageController.text.trim(),
        page: page,
        limit: _pageSize,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _items = fetched;
        _page = page;
        _hasNextPage = fetched.length >= _pageSize;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = _errorText(
          error,
          requiredRole: 'Staff+',
          isPreviewMode: widget.isPreviewMode,
        );
        _isLoading = false;
      });
    }
  }

  Future<void> _openFilterSheet() async {
    final result = await showAdaptiveModalSheet<({String toName, String body})>(
      context: context,
      bottomSheetHeightFactor: null,
      builder: (sheetContext) => DialogControllerScope(
        initialTexts: [_toNameController.text, _messageController.text],
        builder: (context, controllers, _) {
          final toCtrl = controllers[0];
          final bodyCtrl = controllers[1];
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ExpressiveHeaderBar(
                  icon: Icons.filter_list_rounded,
                  title: 'Filter Automod DMails',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: toCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Recipient username',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: bodyCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Message body matches',
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () =>
                          Navigator.of(sheetContext).pop((toName: '', body: '')),
                      child: const Text('Clear'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () => Navigator.of(sheetContext).pop((
                        toName: toCtrl.text.trim(),
                        body: bodyCtrl.text.trim(),
                      )),
                      child: const Text('Apply'),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _toNameController.text = result.toName;
      _messageController.text = result.body;
    });
    await _loadPage(1);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final host =
        widget.accountRepository.activeAccount?.host ?? 'https://e621.net';
    final hasExtraFilter =
        _toNameController.text.trim().isNotEmpty ||
        _messageController.text.trim().isNotEmpty;
    final bottomClearance = listingBottomDockClearanceFor(
      context,
      hasSearchBar: true,
      hasTopRow: true,
    );

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !StaffEmbeddedPaneScope.isEmbeddedOf(
          context,
        ),
        title: const Text('Automod DMails'),
      ),
      body: ListingSignInGate(
        accountRepository: widget.accountRepository,
        sectionTitle: 'Automod DMails',
        description: 'Sign in as Staff+ to view automated moderation notices.',
        onOpenAccountSwitcher: widget.onOpenAccountSwitcher,
        signedInChild: Column(
          children: [
            if (hasExtraFilter)
              ListingTopFilterBar(
                child: ListingFilterChipStrip.chips(
                  chips: [
                    if (_toNameController.text.trim().isNotEmpty)
                      InputChip(
                        label: Text('To: ${_toNameController.text.trim()}'),
                        onPressed: _openFilterSheet,
                        onDeleted: () {
                          setState(() => _toNameController.clear());
                          _loadPage(1);
                        },
                      ),
                    if (_messageController.text.trim().isNotEmpty)
                      InputChip(
                        label: Text(
                          'Body: ${_messageController.text.trim()}',
                        ),
                        onPressed: _openFilterSheet,
                        onDeleted: () {
                          setState(() => _messageController.clear());
                          _loadPage(1);
                        },
                      ),
                  ],
                ),
              ),
            Expanded(
              child: Stack(
                children: [
                  ListingStateBody(
                    isLoading: _isLoading,
                    isEmpty: _items.isEmpty,
                    error: _error,
                    emptyLabel: 'No automod DMails found.',
                    onRetry: () => _loadPage(_page),
                    child: RefreshIndicator(
                      onRefresh: () => _loadPage(_page),
                      child: ListView.separated(
                        padding: EdgeInsets.fromLTRB(
                          16,
                          12,
                          16,
                          bottomClearance,
                        ),
                        itemCount: _items.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final mail = _items[index];
                          return Card(
                            elevation: 0,
                            color: colors.surfaceContainerLow,
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    mail.title,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'To: ${mail.toName ?? '#${mail.toId ?? 0}'}'
                                    '${mail.createdAt != null ? ' • ${_formatStaffDate(mail.createdAt!)}' : ''}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(
                                          color: colors.onSurfaceVariant,
                                        ),
                                  ),
                                  const SizedBox(height: 8),
                                  DTextView(text: mail.body, baseHost: host),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: ListingBottomSearchDock(
                      controller: _titleController,
                      searchBarKey: const ValueKey(
                        'automod_dmails_search_field',
                      ),
                      hintText: 'Search automod DMail title…',
                      onSubmitted: (_) => _loadPage(1),
                      pager: ListingPagerBar(
                        page: _page,
                        canGoPrevious: _page > 1 && !_isLoading,
                        canGoNext: _hasNextPage && !_isLoading,
                        isLoading: _isLoading,
                        onPrevious: () => _loadPage(_page - 1),
                        onNext: () => _loadPage(_page + 1),
                        onJumpToPage: _loadPage,
                      ),
                      trailingActions: [
                        IconButton(
                          tooltip: 'Filter by recipient or body',
                          onPressed: _openFilterSheet,
                          icon: Icon(
                            hasExtraFilter
                                ? Icons.tune_rounded
                                : Icons.tune_outlined,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Refresh automod DMails',
                          onPressed: _isLoading ? null : () => _loadPage(_page),
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// SHARED PRIVATE WIDGETS, VISUAL DIFF ENGINE & HELPERS
// =============================================================================

enum _DiffLineKind { unchanged, removed, added }

class _DiffLine {
  const _DiffLine(this.kind, this.text);
  final _DiffLineKind kind;
  final String text;
}

List<_DiffLine> _computeLineDiff(String previous, String current) {
  final oldLines = previous.replaceAll('\r\n', '\n').split('\n');
  final newLines = current.replaceAll('\r\n', '\n').split('\n');

  final m = oldLines.length;
  final n = newLines.length;
  final lcs = List.generate(m + 1, (_) => List<int>.filled(n + 1, 0));
  for (var i = m - 1; i >= 0; i--) {
    for (var j = n - 1; j >= 0; j--) {
      if (oldLines[i] == newLines[j]) {
        lcs[i][j] = lcs[i + 1][j + 1] + 1;
      } else {
        lcs[i][j] = lcs[i + 1][j] >= lcs[i][j + 1]
            ? lcs[i + 1][j]
            : lcs[i][j + 1];
      }
    }
  }

  final out = <_DiffLine>[];
  var i = 0;
  var j = 0;
  while (i < m && j < n) {
    if (oldLines[i] == newLines[j]) {
      out.add(_DiffLine(_DiffLineKind.unchanged, oldLines[i]));
      i++;
      j++;
    } else if (lcs[i + 1][j] >= lcs[i][j + 1]) {
      out.add(_DiffLine(_DiffLineKind.removed, oldLines[i]));
      i++;
    } else {
      out.add(_DiffLine(_DiffLineKind.added, newLines[j]));
      j++;
    }
  }
  while (i < m) {
    out.add(_DiffLine(_DiffLineKind.removed, oldLines[i++]));
  }
  while (j < n) {
    out.add(_DiffLine(_DiffLineKind.added, newLines[j++]));
  }
  return out;
}

class _InlineDiffCard extends StatelessWidget {
  const _InlineDiffCard({
    required this.entry,
    this.previousEntry,
    this.onCompareAll,
    this.showCompareButton = true,
  });

  final EditHistoryEntry entry;
  final EditHistoryEntry? previousEntry;
  final VoidCallback? onCompareAll;
  final bool showCompareButton;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasDiff = previousEntry != null;
    final diffLines = hasDiff
        ? _computeLineDiff(previousEntry!.body, entry.body)
        : const <_DiffLine>[];

    return Card(
      key: ValueKey('edit_history_card_${entry.id}'),
      elevation: 0,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                AppStatusPill(
                  label: '${entry.versionableType} #${entry.versionableId}',
                  backgroundColor: colors.primaryContainer,
                  foregroundColor: colors.onPrimaryContainer,
                ),
                AppStatusPill(
                  label: 'v${entry.version}',
                  backgroundColor: colors.surfaceContainerHighest,
                  foregroundColor: colors.onSurface,
                ),
                if (hasDiff)
                  AppStatusPill(
                    label: 'Diff vs v${previousEntry!.version}',
                    backgroundColor: colors.tertiaryContainer,
                    foregroundColor: colors.onTertiaryContainer,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Editor: ${entry.userName ?? 'User #${entry.userId}'}'
              '${entry.ipAddr != null ? ' • ${entry.ipAddr}' : ''}'
              '${entry.createdAt != null ? ' • ${_formatStaffDate(entry.createdAt!)}' : ''}',
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            if (entry.subject != null && entry.subject!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Subject: ${entry.subject}',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(12),
              ),
              child: hasDiff
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final line in diffLines)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            color: switch (line.kind) {
                              _DiffLineKind.removed =>
                                colors.errorContainer.withValues(alpha: 0.7),
                              _DiffLineKind.added =>
                                colors.primaryContainer.withValues(alpha: 0.7),
                              _DiffLineKind.unchanged => Colors.transparent,
                            },
                            child: Text(
                              '${switch (line.kind) {
                                _DiffLineKind.removed => '- ',
                                _DiffLineKind.added => '+ ',
                                _DiffLineKind.unchanged => '  ',
                              }}${line.text}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontFamily: 'monospace',
                                color: switch (line.kind) {
                                  _DiffLineKind.removed =>
                                    colors.onErrorContainer,
                                  _DiffLineKind.added =>
                                    colors.onPrimaryContainer,
                                  _DiffLineKind.unchanged => colors.onSurface,
                                },
                              ),
                            ),
                          ),
                      ],
                    )
                  : SelectableText(
                      entry.body.isEmpty ? '(Empty revision)' : entry.body,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                      ),
                    ),
            ),
            if (showCompareButton && onCompareAll != null) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  key: ValueKey('edit_history_compare_${entry.id}'),
                  onPressed: onCompareAll,
                  icon: const Icon(Icons.compare_arrows_rounded, size: 18),
                  label: const Text('All revisions'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StaffToolCardGroup extends StatelessWidget {
  const _StaffToolCardGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                indent: 56,
                color: colors.outlineVariant.withValues(alpha: 0.4),
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _StaffToolTile extends StatelessWidget {
  const _StaffToolTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: colors.secondaryContainer,
        foregroundColor: colors.onSecondaryContainer,
        child: Icon(icon, size: 20),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    );
  }
}

Future<bool> _confirmStaffAction(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  bool isDestructive = false,
}) {
  return confirmExpressiveActionDialog(
    context: context,
    title: title,
    message: message,
    confirmLabel: confirmLabel,
    isDestructive: isDestructive,
    confirmKey: const ValueKey('staff_confirm_action_button'),
  );
}

void _showStaffSnack(BuildContext context, String message) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

bool _isPreviewPermissions(
  UserPermissions? perms, [
  UserPermissionsController? controller,
]) {
  return (controller?.staffPreviewOverride ?? false) ||
      (perms?.levelString.contains('Preview') ?? false);
}

String _errorText(
  Object error, {
  String? requiredRole,
  bool isPreviewMode = false,
}) {
  int? statusCode;
  String fallback;
  if (error is ApiException) {
    statusCode = error.statusCode;
    fallback = error.message;
  } else if (error is DioException) {
    final inner = error.error;
    if (inner is ApiException) {
      statusCode = inner.statusCode;
      fallback = inner.message;
    } else {
      statusCode = error.response?.statusCode;
      fallback = NetworkSecurity.sanitizeErrorMessage(
        error,
        fallback: 'Network request failed.',
      );
    }
  } else {
    fallback = NetworkSecurity.sanitizeErrorMessage(error);
  }

  if (statusCode == 403) {
    final role = requiredRole ?? 'e621 Staff+';
    final previewNote = isPreviewMode
        ? ' Staff Preview Mode lets you browse the UI, but the server requires '
              'real $role permissions.'
        : ' Your current e621/e926 account does not have $role server '
              'permissions.';
    return 'Access denied (403): $role permissions are required.$previewNote';
  }
  return fallback;
}

String _formatStaffDate(DateTime date) {
  final local = date.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '$y-$m-$d $hh:$mm';
}

String _formatFileSize(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
}
