import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'demo_controller.dart';
import 'relay_settings.dart';
import 'settings_section.dart';

/// Modes are named sets of rules, such as "Only family" or "Work". One is on at a
/// time; the Rules tab always shows and edits the one that is on, so what you see
/// there is what buzzes now. Quiet hours and pauses belong to every mode.

typedef Perform = void Function(Future<void> Function());

IconData modeIcon(String id) => switch (id) {
  'work' => Icons.work_outline,
  'people' => Icons.group_outlined,
  'person' => Icons.person_outline,
  'bedtime' => Icons.bedtime_outlined,
  'fitness' => Icons.fitness_center,
  'car' => Icons.directions_car_outlined,
  'mail' => Icons.mail_outline,
  'star' => Icons.star_outline,
  'focus' => Icons.center_focus_strong_outlined,
  _ => Icons.home_outlined,
};

/// Spoken and tooltip names for [modeIcon].
String modeIconLabel(String id) => switch (id) {
  'work' => 'Work',
  'people' => 'People',
  'person' => 'Person',
  'bedtime' => 'Sleep',
  'fitness' => 'Workout',
  'car' => 'Driving',
  'mail' => 'Mail',
  'star' => 'Star',
  'focus' => 'Focus',
  _ => 'Home',
};

/// Whether the app shows modes at all: a single mode looks like no modes.
bool hasModes(RelaySettings settings) => settings.modes.length > 1;

/// What [mode] lets through, stressing its limits: "6 apps · all calls",
/// "3 saved chats · 2 callers", "Mail · calls off", "Calls only".
String modeSummary(DemoController controller, RelayMode mode) {
  final installed = {for (final app in controller.apps) app['packageName']};
  Set<String> present(Set<String> packages) => controller.apps.isEmpty
      ? packages
      : packages.where(installed.contains).toSet();
  final open = present(mode.selectedApps.difference(mode.onlySavedApps));
  final restricted = present(mode.onlySavedApps);
  final parts = [
    if (open.length == 1 && controller.apps.isNotEmpty)
      controller.appLabel(open.single)
    else if (open.isNotEmpty)
      '${open.length} ${open.length == 1 ? 'app' : 'apps'}',
    if (restricted.isNotEmpty)
      '${mode.savedChats} saved ${mode.savedChats == 1 ? 'chat' : 'chats'}',
  ];
  final calls = !mode.calls
      ? 'calls off'
      : mode.onlyCallers
      ? '${mode.callers} ${mode.callers == 1 ? 'caller' : 'callers'}'
            '${mode.appCalls ? '' : ' · phone only'}'
      : mode.appCalls
      ? 'all calls'
      : 'phone calls';
  if (parts.isEmpty) {
    if (!mode.calls) return 'Nothing buzzes';
    if (mode.onlyCallers) return 'Calls only · $calls';
    return mode.appCalls ? 'Calls only' : 'Phone calls only';
  }
  final text = [...parts, calls].join(' · ');
  return text[0].toUpperCase() + text.substring(1);
}

/// Switches to [mode] and offers to switch back while the earlier mode exists.
Future<void> _switchTo(
  BuildContext context,
  DemoController controller,
  Perform perform,
  RelayMode mode,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final previous = controller.settings.activeMode;
  if (previous?.id == mode.id) return;
  unawaited(HapticFeedback.selectionClick());
  await controller.switchMode(mode.id);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        key: const ValueKey('mode-switched'),
        persist: false,
        duration: const Duration(seconds: 4),
        content: Text('${mode.name} is on'),
        action: previous == null
            ? null
            : SnackBarAction(
                label: 'Undo',
                onPressed: () {
                  // Only while nothing changed since: the earlier mode still
                  // exists and the one switched to is still on (creating a
                  // mode switches to it).
                  final settings = controller.settings;
                  final exists = settings.modes.any((m) => m.id == previous.id);
                  if (!exists ||
                      settings.activeModeId != mode.id ||
                      controller.changingRelay) {
                    return;
                  }
                  perform(() => controller.switchMode(previous.id));
                },
              ),
      ),
    );
}

/// The quick switcher, from Home and the top of Rules. [openRules] shows the
/// Rules tab, for a new mode opened from Home; Rules itself passes null.
Future<void> showModeSheet(
  BuildContext context,
  DemoController controller,
  Perform perform, {
  VoidCallback? openRules,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (sheet) => AnimatedBuilder(
    animation: controller,
    builder: (sheet, _) {
      final settings = controller.settings;
      return SafeArea(
        child: ListView(
          key: const ValueKey('mode-sheet'),
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 8),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                'Switch mode',
                style: Theme.of(sheet).textTheme.titleLarge,
              ),
            ),
            for (final mode in settings.modes)
              _ModeTile(
                controller: controller,
                mode: mode,
                onTap: controller.changingRelay
                    ? null
                    : () {
                        Navigator.pop(sheet);
                        perform(
                          () => _switchTo(context, controller, perform, mode),
                        );
                      },
              ),
            const Divider(indent: 24, endIndent: 24),
            if (settings.modes.length < RelayModeLimits.maxModes)
              ListTile(
                key: const ValueKey('sheet-new-mode'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: const Icon(Icons.add),
                title: const Text('New mode'),
                onTap: () {
                  Navigator.pop(sheet);
                  createMode(context, controller, openRules: openRules);
                },
              ),
            ListTile(
              key: const ValueKey('manage-modes'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: const Icon(Icons.tune),
              title: const Text('Manage modes'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.pop(sheet);
                openModesPage(
                  context,
                  controller,
                  perform,
                  openRules: openRules,
                );
              },
            ),
          ],
        ),
      );
    },
  ),
);

class _ModeTile extends StatelessWidget {
  const _ModeTile({
    required this.controller,
    required this.mode,
    this.onTap,
    this.trailing,
  });
  final DemoController controller;
  final RelayMode mode;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final on = mode.id == controller.settings.activeModeId;
    return ListTile(
      key: ValueKey('mode-${mode.id}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 24),
      selected: on,
      leading: Icon(modeIcon(mode.icon)),
      title: Text(mode.name, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        modeSummary(controller, mode),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing:
          trailing ?? (on ? Icon(Icons.check, color: colors.primary) : null),
      onTap: onTap,
    );
  }
}

void openModesPage(
  BuildContext context,
  DemoController controller,
  Perform perform, {
  VoidCallback? openRules,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => ModesPage(
      controller: controller,
      perform: perform,
      openRules: openRules,
    ),
  ),
);

/// Every mode: switch, add, rename, delete.
class ModesPage extends StatelessWidget {
  const ModesPage({
    super.key,
    required this.controller,
    required this.perform,
    this.openRules,
  });
  final DemoController controller;
  final Perform perform;
  final VoidCallback? openRules;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      final settings = controller.settings;
      final theme = Theme.of(context);
      final busy = controller.changingRelay;
      final full = settings.modes.length >= RelayModeLimits.maxModes;
      return Scaffold(
        appBar: AppBar(title: const Text('Modes')),
        body: ListView(
          key: const ValueKey('modes-scroll'),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            Text(
              'Keep different rules for different moments, like “Only family” '
              'or “Work”, and switch with one tap. Rules always shows the mode '
              'that’s on. Quiet hours and pauses apply to every mode.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 24),
            SettingsSection(
              title: 'Your modes',
              children: [
                for (final mode in settings.modes)
                  _ModeTile(
                    controller: controller,
                    mode: mode,
                    onTap: busy
                        ? null
                        : () => perform(
                            () => _switchTo(context, controller, perform, mode),
                          ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (mode.id == settings.activeModeId)
                          Icon(Icons.check, color: theme.colorScheme.primary),
                        PopupMenuButton<String>(
                          key: ValueKey('mode-menu-${mode.id}'),
                          tooltip: 'More for ${mode.name}',
                          enabled: !busy,
                          onSelected: (choice) => choice == 'edit'
                              ? showModeEditor(context, controller, mode: mode)
                              : _delete(context, mode),
                          itemBuilder: (_) => [
                            const PopupMenuItem(
                              value: 'edit',
                              child: Text('Rename'),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              enabled: settings.modes.length > 1,
                              child: const Text('Delete'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            FilledButton.tonalIcon(
              key: const ValueKey('new-mode'),
              onPressed: busy || full
                  ? null
                  : () => createMode(context, controller, openRules: openRules),
              icon: const Icon(Icons.add),
              label: const Text('New mode'),
            ),
            if (full)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'You can have up to ${RelayModeLimits.maxModes} modes.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
        ),
      );
    },
  );

  Future<void> _delete(BuildContext context, RelayMode mode) async {
    final settings = controller.settings;
    final index = settings.modes.indexWhere((m) => m.id == mode.id);
    final active = mode.id == settings.activeModeId;
    // The phone switches to the mode before it, or the next one if it was first.
    final next = settings.modes[index > 0 ? index - 1 : 1];
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        key: const ValueKey('delete-mode-dialog'),
        title: Text('Delete “${mode.name}”?'),
        content: Text(
          active
              ? 'Its rules are deleted too, and ${next.name} turns on.'
              : 'Its rules are deleted too.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('confirm-delete-mode'),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    // An Undo offered earlier could point at this mode.
    messenger.hideCurrentSnackBar();
    perform(() => controller.deleteMode(mode.id));
  }
}

/// Creates a mode, a copy of the one that's on, and opens Rules so it can be
/// customized right away. The copy changes nothing until it is edited.
Future<void> createMode(
  BuildContext context,
  DemoController controller, {
  VoidCallback? openRules,
}) async {
  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final created = await showModeEditor(context, controller);
  if (!created) return;
  // An Undo from an earlier switch would switch away from the new mode.
  messenger.hideCurrentSnackBar();
  navigator.popUntil((route) => route.isFirst);
  openRules?.call();
}

/// Names a new mode or renames [mode]; true once saved. A bottom sheet that
/// stays above the keyboard, with the save button always in view.
Future<bool> showModeEditor(
  BuildContext context,
  DemoController controller, {
  RelayMode? mode,
}) async =>
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheet) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
        child: _ModeEditor(controller: controller, mode: mode),
      ),
    ) ??
    false;

class _ModeEditor extends StatefulWidget {
  const _ModeEditor({required this.controller, this.mode});
  final DemoController controller;
  final RelayMode? mode;

  @override
  State<_ModeEditor> createState() => _ModeEditorState();
}

class _ModeEditorState extends State<_ModeEditor> {
  late final _name = TextEditingController(text: widget.mode?.name);
  late var _icon = widget.mode?.icon ?? 'star';
  String? _error;
  var _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String? _problem(String name) {
    if (name.isEmpty) return 'Give the mode a name.';
    final taken = widget.controller.settings.modes.any(
      (m) =>
          m.id != widget.mode?.id && m.name.toLowerCase() == name.toLowerCase(),
    );
    return taken ? 'You already have a mode called “$name”.' : null;
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final problem = _problem(name);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final mode = widget.mode;
      if (mode == null) {
        await widget.controller.createMode(name, _icon);
      } else {
        await widget.controller.editMode(mode.id, name, _icon);
      }
      if (mounted) Navigator.pop(context, true);
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = error.message ?? 'Could not save. Try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final creating = widget.mode == null;
    final current = widget.controller.settings.activeMode?.name;
    Widget icon(String id) => Expanded(
      child: Center(
        child: IconButton(
          key: ValueKey('mode-icon-$id'),
          isSelected: id == _icon,
          tooltip: modeIconLabel(id),
          onPressed: _saving ? null : () => setState(() => _icon = id),
          icon: Icon(modeIcon(id)),
          style: IconButton.styleFrom(
            backgroundColor: id == _icon
                ? theme.colorScheme.secondaryContainer
                : null,
          ),
        ),
      ),
    );
    const icons = RelayModeLimits.icons;
    return SingleChildScrollView(
      key: const ValueKey('mode-editor'),
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            creating ? 'New mode' : 'Rename mode',
            style: theme.textTheme.titleLarge,
          ),
          if (creating) ...[
            const SizedBox(height: 4),
            Text(
              current == null
                  ? 'Copies your rules and switches to your new mode.'
                  : 'Copies $current’s rules and switches to your new mode.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('mode-name'),
            controller: _name,
            autofocus: true,
            enabled: !_saving,
            maxLength: RelayModeLimits.maxName,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: 'Name',
              hintText: 'Only family',
              errorText: _error,
            ),
            onSubmitted: (_) => _save(),
          ),
          Row(children: [for (final id in icons.take(5)) icon(id)]),
          Row(children: [for (final id in icons.skip(5)) icon(id)]),
          const SizedBox(height: 16),
          FilledButton(
            key: const ValueKey('save-mode'),
            onPressed: _saving ? null : _save,
            child: Text(creating ? 'Create & customize' : 'Save'),
          ),
        ],
      ),
    );
  }
}
