// limits.js — converts a CodexBar dashboard-v1 snapshot into notch-feed
// "quota" records. Run by `notch-feed limits`.
// SPDX-License-Identifier: GPL-3.0-only
//
//   osascript -l JavaScript limits.js <snapshot.json> <feed folder>
//
// Only provider id, window label, used percentage and reset time are
// written. Identity (email, plan), credits and cost are dropped.

ObjC.import('Foundation');

function safeId(value) {
  return String(value).replace(/[^A-Za-z0-9._-]/g, '').replace(/^\.+/, '').slice(0, 100);
}

function clean(value, max) {
  return String(value).replace(/["\\\u0000-\u001f]/g, '').trim().slice(0, max);
}

function writeAtomically(path, text) {
  return $(text).writeToFileAtomicallyEncodingError(path, true, $.NSUTF8StringEncoding, null);
}

function run(argv) {
  const snapshotPath = argv[0], feedDir = argv[1];
  const text = $.NSString.stringWithContentsOfFileEncodingError(snapshotPath, $.NSUTF8StringEncoding, null);
  if (text.isNil()) throw new Error('cannot read snapshot');
  const snapshot = JSON.parse(text.js);
  if (snapshot.schemaVersion !== 1 || !Array.isArray(snapshot.providers)) throw new Error('unsupported snapshot');

  let written = 0;
  snapshot.providers.forEach(function (provider) {
    if (!provider || provider.enabled === false || !Array.isArray(provider.windows)) return;
    const source = safeId(provider.id || '');
    if (!source) return;
    const updatedAt = provider.updatedAt || snapshot.generatedAt;

    provider.windows.forEach(function (window) {
      if (!window) return;
      let used = window.usedPercent;
      if (typeof used !== 'number' && typeof window.remainingPercent === 'number') used = 100 - window.remainingPercent;
      if (typeof used !== 'number' || !isFinite(used)) return;

      const kind = safeId(window.kind || window.label || 'limit');
      const record = {
        v: 1,
        kind: 'quota',
        source: source,
        label: clean(window.label || window.kind || 'Limit', 24),
        usedPercent: Math.max(0, Math.min(100, used)),
        updatedAt: updatedAt,
      };
      if (window.resetAt) record.resetsAt = window.resetAt;

      const id = safeId('limits-' + source + '-' + kind);
      if (writeAtomically(feedDir + '/' + id + '.json', JSON.stringify(record) + '\n')) written += 1;
    });
  });
  return 'wrote ' + written + ' quota record(s)';
}
