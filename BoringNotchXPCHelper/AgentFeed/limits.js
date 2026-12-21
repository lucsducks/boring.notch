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

// "Session" for 5-hour windows, "Weekly" for 7-day ones; Boring Notch
// translates these two labels.
function windowLabel(minutes) {
  if (minutes === 300) return { kind: 'session', label: 'Session' };
  if (minutes === 10080) return { kind: 'weekly', label: 'Weekly' };
  if (typeof minutes === 'number' && minutes > 0) {
    const hours = Math.round(minutes / 60);
    return { kind: hours + 'h', label: hours >= 48 ? Math.round(hours / 24) + 'd' : hours + 'h' };
  }
  return { kind: 'limit', label: 'Limit' };
}

function quotaRecord(source, label, window, updatedAt) {
  if (!window || typeof window.usedPercent !== 'number' || !isFinite(window.usedPercent)) return null;
  const record = {
    v: 1,
    kind: 'quota',
    source: source,
    label: clean(label, 24),
    usedPercent: Math.max(0, Math.min(100, window.usedPercent)),
    updatedAt: updatedAt,
  };
  if (window.resetsAt) record.resetsAt = window.resetsAt;
  return record;
}

// CodexBar app's shared cache (Settings → shareUsageWithCLI): the numbers the
// app already fetched with its own sign-in. Reading it starts no fetch, so
// no browser cookies or Keychain items are ever touched for this.
function writeFromAppCache(cache, feedDir) {
  let written = 0;
  cache.entries.forEach(function (entry) {
    if (!entry || !entry.usage) return;
    const source = safeId(entry.provider || '');
    if (!source) return;
    const usage = entry.usage;
    const records = [];
    ['primary', 'secondary', 'tertiary'].forEach(function (slot) {
      const window = usage[slot];
      if (!window) return;
      const name = windowLabel(window.windowMinutes);
      records.push([name.kind, quotaRecord(source, name.label, window, usage.updatedAt)]);
    });
    (usage.extraRateWindows || []).forEach(function (extra) {
      if (!extra || !extra.window) return;
      records.push([safeId(extra.id || 'extra'), quotaRecord(source, extra.title || 'Limit', extra.window, usage.updatedAt)]);
    });
    records.forEach(function (pair) {
      if (!pair[1]) return;
      const id = safeId('limits-' + source + '-' + pair[0]);
      if (writeAtomically(feedDir + '/' + id + '.json', JSON.stringify(pair[1]) + '\n')) written += 1;
    });
  });
  return 'wrote ' + written + ' quota record(s)';
}

function run(argv) {
  const snapshotPath = argv[0], feedDir = argv[1];
  const text = $.NSString.stringWithContentsOfFileEncodingError(snapshotPath, $.NSUTF8StringEncoding, null);
  if (text.isNil()) throw new Error('cannot read snapshot');
  const snapshot = JSON.parse(text.js);
  if (Array.isArray(snapshot.entries)) return writeFromAppCache(snapshot, feedDir);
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
