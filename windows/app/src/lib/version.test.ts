// The version shown in Settings is the one the installer and the updater use.
import { expect, test } from 'vitest';
import { APP_VERSION } from './version';
import conf from '../../../src-tauri/tauri.conf.json?raw';
import cargo from '../../../src-tauri/Cargo.toml?raw';
import lock from '../../../src-tauri/Cargo.lock?raw';

test('one version everywhere', () => {
  expect(APP_VERSION).toMatch(/^\d+\.\d+\.\d+$/);
  expect(JSON.parse(conf).version).toBe(APP_VERSION);
  expect(/^\[package\][^[]*?^version = "([^"]+)"/m.exec(cargo)?.[1]).toBe(APP_VERSION);
  const pkg = /^name = "([^"]+)"/m.exec(/^\[package\][^[]*?^name = "[^"]+"/m.exec(cargo)?.[0] ?? '')?.[1];
  expect(pkg).toBeTruthy();
  const entry = lock.split('[[package]]').find((b) => b.includes(`name = "${pkg}"\n`));
  expect(/version = "([^"]+)"/.exec(entry ?? '')?.[1]).toBe(APP_VERSION);
});
