---
name: doctor
description: Check that a serial-build project is set up right on this Mac (the config, the plugin switched on, the installed version against the published one, auto-update, the copies of the plugin's scripts its CI runs, and the fleet when the config sends work to it) and fix what it finds with the owner's yes. Use when a guard seems not to fire, after cloning a project onto a new Mac, or when the owner asks whether the plugin is set up.
argument-hint: Optional project folder, default the project of the working folder, or every project below it
disable-model-invocation: true
---

Folder asked for: "$ARGUMENTS" (empty means the working folder).

1. Run `sh "${CLAUDE_PLUGIN_ROOT}/scripts/doctor.sh" $ARGUMENTS` and show the owner its output as
   it is. Each ERROR and WARN line names its fix.
2. List the fixes in one short numbered list, ERROR lines first, and ask the owner which to make.
   A fix to a committed file (`.claude/settings.json`, `scripts/serial-build/`) goes in a commit of
   its own ("Tooling: <the fix>"), on the branch the project's rules say tooling changes go on. A
   fix that changes this Mac only (`claude plugin update`, `claude plugin enable`) is run as the
   line gives it. A config error is the project's own decision: name it, and change the config
   only on the owner's word.
3. Run the doctor again and show its last line. Tell the owner to restart the session when a fix
   updated or enabled the plugin, since a running session keeps the version it started with.
