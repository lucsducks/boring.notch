// claude-settings.js — adds or removes notch-feed hooks in Claude Code's
// settings.json. Run by `notch-feed install|uninstall`.
// SPDX-License-Identifier: GPL-3.0-only
//
//   osascript -l JavaScript claude-settings.js <add|remove> <activity|approvals> <settings.json> <notch-feed path>
//
// Only entries whose command points at this notch-feed are touched; every
// other hook and setting is kept as is. Invalid JSON aborts without writing.

ObjC.import('Foundation');

function hookGroups(group, command) {
  const q = '"' + command + '"';
  if (group === 'activity') {
    return {
      UserPromptSubmit: [{ hooks: [{ type: 'command', command: q + ' event claude-code running', timeout: 5 }] }],
      Notification: [{ matcher: 'permission_prompt', hooks: [{ type: 'command', command: q + ' event claude-code waiting', timeout: 5 }] }],
      Stop: [{ hooks: [{ type: 'command', command: q + ' event claude-code done', timeout: 5 }] }],
      SessionEnd: [{ hooks: [{ type: 'command', command: q + ' event claude-code clear', timeout: 5 }] }],
    };
  }
  if (group === 'approvals') {
    return {
      // Must outlast notch-feed's own wait (45 s by default).
      PermissionRequest: [{ hooks: [{ type: 'command', command: q + ' approve claude-code', timeout: 60 }] }],
    };
  }
  throw new Error('unknown group ' + group);
}

function isOurs(hook, command, group) {
  if (!hook || typeof hook.command !== 'string' || hook.command.indexOf(command) === -1) return false;
  const marker = group === 'approvals' ? ' approve claude-code' : ' event claude-code';
  return hook.command.indexOf(marker) !== -1;
}

function removeOurs(settings, command, group) {
  const hooks = settings.hooks || {};
  Object.keys(hooks).forEach(function (event) {
    if (!Array.isArray(hooks[event])) return;
    hooks[event] = hooks[event]
      .map(function (entry) {
        if (!entry || !Array.isArray(entry.hooks)) return entry;
        const kept = entry.hooks.filter(function (hook) { return !isOurs(hook, command, group); });
        return kept.length === entry.hooks.length ? entry : Object.assign({}, entry, { hooks: kept });
      })
      .filter(function (entry) { return !entry || !Array.isArray(entry.hooks) || entry.hooks.length > 0; });
    if (hooks[event].length === 0) delete hooks[event];
  });
  if (settings.hooks && Object.keys(settings.hooks).length === 0) delete settings.hooks;
}

function run(argv) {
  const action = argv[0], group = argv[1], path = argv[2], command = argv[3];
  if (!action || !group || !path || !command) throw new Error('usage: <add|remove> <group> <settings.json> <notch-feed>');

  let settings = {};
  if ($.NSFileManager.defaultManager.fileExistsAtPath(path)) {
    const text = $.NSString.stringWithContentsOfFileEncodingError(path, $.NSUTF8StringEncoding, null);
    const body = text.isNil() ? '' : text.js;
    if (body.trim() !== '') settings = JSON.parse(body); // throws on invalid JSON: nothing is written
    if (typeof settings !== 'object' || settings === null || Array.isArray(settings)) throw new Error('settings.json is not an object');
  }

  // Idempotent: always drop our previous entries first.
  removeOurs(settings, command, group);

  if (action === 'add') {
    settings.hooks = settings.hooks || {};
    const groups = hookGroups(group, command);
    Object.keys(groups).forEach(function (event) {
      settings.hooks[event] = (settings.hooks[event] || []).concat(groups[event]);
    });
  } else if (action !== 'remove') {
    throw new Error('unknown action ' + action);
  }

  const output = $(JSON.stringify(settings, null, 2) + '\n');
  if (!output.writeToFileAtomicallyEncodingError(path, true, $.NSUTF8StringEncoding, null)) {
    throw new Error('could not write ' + path);
  }
  return action + ' ' + group + ': ' + path;
}
