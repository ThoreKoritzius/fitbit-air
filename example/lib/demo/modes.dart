import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'demo_controller.dart';
import 'relay_settings.dart';
import 'settings_section.dart';

/// Modes are named sets of rules, such as "Only family" or "Work". One is on at a
/// time; the Rules tab always shows and edits the one that is on, so what you see
/// there is what buzzes now. Quiet hours and pauses belong to every mode.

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

/// Switches to [mode] and offers to switch back.
Future<void> _switchTo(
  BuildContext context,
  DemoController controller,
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
                onPressed: () => controller.switchMode(previous.id),
              ),
      ),
    );
}

/// The quick switcher, from Home and the top of Rules.
Future<void> showModeSheet(
  BuildContext context,
  DemoController controller,
  void Function(Future<void> Function()) perform,
) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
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
              child: Text('Mode', style: Theme.of(sheet).textTheme.titleLarge),
            ),
            for (final mode in settings.modes)
              _ModeTile(
                controller: controller,
                mode: mode,
                onTap: controller.changingRelay
                    ? null
                    : () {
                        Navigator.pop(sheet);
                        perform(() => _switchTo(context, controller, mode));
                      },
              ),
            const Divider(indent: 24, endIndent: 24),
            ListTile(
              key: const ValueKey('manage-modes'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Edit modes'),
              onTap: () {
                Navigator.pop(sheet);
                openModesPage(context, controller, perform);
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
        controller.whatBuzzes(mode.selectedApps, calls: mode.calls),
        maxLines: 1,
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
  void Function(Future<void> Function()) perform,
) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => ModesPage(controller: controller, perform: perform),
  ),
);

/// Every mode: switch, add, rename, delete.
class ModesPage extends StatelessWidget {
  const ModesPage({super.key, required this.controller, required this.perform});
  final DemoController controller;
  final void Function(Future<void> Function()) perform;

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
                            () => _switchTo(context, controller, mode),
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
                              ? editMode(context, controller, mode: mode)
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
                  : () => editMode(context, controller),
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
    if (confirmed == true) perform(() => controller.deleteMode(mode.id));
  }
}

/// Names a new mode, a copy of the one that's on, or renames [mode].
Future<void> editMode(
  BuildContext context,
  DemoController controller, {
  RelayMode? mode,
}) => showDialog<void>(
  context: context,
  builder: (_) => _ModeEditor(controller: controller, mode: mode),
);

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
    final messenger = ScaffoldMessenger.of(context);
    try {
      final mode = widget.mode;
      if (mode == null) {
        await widget.controller.createMode(name, _icon);
      } else {
        await widget.controller.editMode(mode.id, name, _icon);
      }
      if (!mounted) return;
      Navigator.pop(context);
      if (mode == null) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              persist: false,
              content: Text('$name is on. Change its rules in Rules.'),
            ),
          );
      }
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
    final creating = widget.mode == null;
    final current = widget.controller.settings.activeMode?.name;
    return AlertDialog(
      key: const ValueKey('mode-editor'),
      title: Text(creating ? 'New mode' : 'Rename mode'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (creating) ...[
              Text(
                current == null
                    ? 'It starts with your current rules and turns on right away, so nothing changes until you edit it.'
                    : 'It starts as a copy of $current and turns on right away, so nothing changes until you edit it.',
              ),
              const SizedBox(height: 16),
            ],
            TextField(
              key: const ValueKey('mode-name'),
              controller: _name,
              autofocus: true,
              enabled: !_saving,
              maxLength: RelayModeLimits.maxName,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'Name',
                hintText: 'Only family',
                errorText: _error,
              ),
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final icon in RelayModeLimits.icons)
                  IconButton(
                    key: ValueKey('mode-icon-$icon'),
                    isSelected: icon == _icon,
                    tooltip: modeIconLabel(icon),
                    onPressed: _saving
                        ? null
                        : () => setState(() => _icon = icon),
                    icon: Icon(modeIcon(icon)),
                    style: IconButton.styleFrom(
                      backgroundColor: icon == _icon
                          ? Theme.of(context).colorScheme.secondaryContainer
                          : null,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('save-mode'),
          onPressed: _saving ? null : _save,
          child: Text(creating ? 'Create' : 'Save'),
        ),
      ],
    );
  }
}
