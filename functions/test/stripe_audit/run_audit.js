'use strict';

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const repoRoot = path.resolve(__dirname, '../../..');
const rulesPath = path.join(repoRoot, 'firebase', 'firestore.rules');
const testFile = path.join(__dirname, 'stripe_audit.test.js');
const port = Number(process.env.STRIPE_AUDIT_FIRESTORE_PORT || 8188);

const tmpConfigPath = path.join(
  os.tmpdir(),
  `flash_ink_stripe_audit_firebase_${process.pid}.json`
);

const config = {
  firestore: {
    rules: rulesPath,
  },
  emulators: {
    firestore: {
      host: '127.0.0.1',
      port,
    },
    singleProjectMode: true,
  },
};

fs.writeFileSync(tmpConfigPath, JSON.stringify(config, null, 2));

try {
  const testCmd = `${JSON.stringify(process.execPath)} --test ${JSON.stringify(testFile)}`;
  const res = spawnSync(
    'firebase',
    [
      'emulators:exec',
      '--only',
      'firestore',
      '--project',
      'demo-flash-ink-audit',
      '--config',
      tmpConfigPath,
      testCmd,
    ],
    {
      cwd: repoRoot,
      stdio: 'inherit',
      env: process.env,
    }
  );
  process.exit(res.status ?? 1);
} finally {
  try {
    fs.unlinkSync(tmpConfigPath);
  } catch (_) {}
}
