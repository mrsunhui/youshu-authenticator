import assert from 'node:assert/strict';
import { test } from 'node:test';

import { shouldUseStrongAuth } from '../entry/src/main/ets/core/AuthPolicy.ets';
import {
  canAutoClearClipboard, isClipboardClearDue, shouldClearClipboard
} from '../entry/src/main/ets/core/ClipboardPolicy.ets';

test('ATL3 is selected only when every ATL2 method also supports it', () => {
  assert.equal(shouldUseStrongAuth([1, 2, 3], [3, 1, 2]), true);
  assert.equal(shouldUseStrongAuth([1, 2], [1, 2, 4]), true);
  assert.equal(shouldUseStrongAuth([1, 2, 3], [1, 2]), false);
  assert.equal(shouldUseStrongAuth([1, 2], []), false);
});

test('ATL3 is not selected without an available ATL2 method', () => {
  assert.equal(shouldUseStrongAuth([], []), false);
  assert.equal(shouldUseStrongAuth([], [1, 2]), false);
});

test('Clipboard auto-clear is enabled from API 18', () => {
  assert.equal(canAutoClearClipboard(17), false);
  assert.equal(canAutoClearClipboard(18), true);
  assert.equal(canAutoClearClipboard(26), true);
});

test('Clipboard guard clears only when the clipboard version is unchanged', () => {
  assert.equal(shouldClearClipboard(7, 7), true);
  assert.equal(shouldClearClipboard(7, 8), false);
  assert.equal(shouldClearClipboard(8, 7), false);
});

test('Clipboard guard is due at and after its expiry time', () => {
  assert.equal(isClipboardClearDue(1000, 999), false);
  assert.equal(isClipboardClearDue(1000, 1000), true);
  assert.equal(isClipboardClearDue(1000, 1001), true);
});
