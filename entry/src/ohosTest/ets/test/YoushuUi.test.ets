import { abilityDelegatorRegistry, Component, Driver, MatchPattern, ON } from '@kit.TestKit';
import type { Want } from '@kit.AbilityKit';
import { describe, expect, it } from '@ohos/hypium';

const BUNDLE_NAME = 'cn.sh.youshu.authenticator';
const BACKUP_FIXTURE_NAME = 'youshu-ui-import.ys2fa';
const BACKUP_FIXTURE_PASSWORD = 'YoushuTestBackup2027';
const GOOGLE_MIGRATION_URI = 'otpauth-migration://offline?data=CisKBkhlbGxvIRINVUkgTWlncmF0ZWQgQRoMVUkgTWlncmF0aW9uIAEoATACCisKBkhlbGxvIRINVUkgTWlncmF0ZWQgQhoMVUkgTWlncmF0aW9uIAIoAjACEAE';

async function waitForText(driver: Driver, text: string, timeoutMs: number): Promise<Component | null> {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    try {
      const component = await driver.findComponent(ON.text(text));
      if (component) {
        return component;
      }
    } catch (_) {
    }
    await driver.delayMs(200);
  }
  return null;
}

async function waitForEnabledText(driver: Driver, text: string, timeoutMs: number): Promise<Component | null> {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    try {
      const component = await driver.findComponent(ON.text(text));
      if (component) {
        const enabled = await component.isEnabled();
        if (enabled) {
          return component;
        }
      }
    } catch (_) {
    }
    await driver.delayMs(200);
  }
  return null;
}

// The system file picker can swallow the first focus tap after it closes; retry until the form accepts the password.
async function fillBackupPassword(driver: Driver, password: string): Promise<Component | null> {
  for (let attempt = 0; attempt < 3; attempt++) {
    await driver.delayMs(attempt === 0 ? 500 : 300);
    const field = await waitForId(driver, 'backupPassword', 3000);
    if (field === null) {
      return null;
    }
    try {
      await field.click();
      await driver.delayMs(250);
      await field.inputText(password);
    } catch (_) {
      continue;
    }
    const decrypt = await waitForEnabledText(driver, '解密并继续', 2000);
    if (decrypt !== null) {
      return decrypt;
    }
  }
  return null;
}

async function waitForId(driver: Driver, id: string, timeoutMs: number): Promise<Component | null> {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    try {
      const component = await driver.findComponent(ON.id(id));
      if (component) {
        return component;
      }
    } catch (_) {
    }
    await driver.delayMs(200);
  }
  return null;
}

async function waitForTextContaining(driver: Driver, text: string, timeoutMs: number): Promise<Component | null> {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    try {
      const component = await driver.findComponent(ON.text(text, MatchPattern.CONTAINS));
      if (component) {
        return component;
      }
    } catch (_) {
    }
    await driver.delayMs(200);
  }
  return null;
}

async function ensureHome(driver: Driver): Promise<boolean> {
  // A cold start can still be loading security settings; do not back out of the app too early.
  for (let attempt = 0; attempt < 4; attempt++) {
    const marker = await waitForText(driver, 'TOTP · 本地令牌库', attempt === 0 ? 8000 : 3000);
    if (marker !== null) {
      return true;
    }
    await driver.pressBack();
    await driver.delayMs(500);
  }
  return false;
}

async function launchApp(): Promise<void> {
  const delegator = abilityDelegatorRegistry.getAbilityDelegator();
  const want: Want = {
    bundleName: BUNDLE_NAME,
    abilityName: 'EntryAbility',
    moduleName: 'entry'
  };
  await delegator.startAbility(want);
}

export default function youshuUiTest() {
  describe('YoushuUiSmoke', () => {
    it('opensHomeAndSettings', 0, async () => {
      await launchApp();
      const driver = Driver.create();
      await driver.delayMs(1500);
      expect(await ensureHome(driver)).assertTrue();

      const settings = await waitForText(driver, '设置', 5000);
      expect(settings !== null).assertTrue();
      if (settings === null) {
        return;
      }
      await settings.click();

      const protection = await waitForText(driver, '访问保护', 3000);
      expect(protection !== null).assertTrue();

      const lightBefore = await waitForText(driver, '当前使用浅色界面', 1000);
      const darkBefore = await waitForText(driver, '当前使用深色界面', 1000);
      expect(lightBefore !== null || darkBefore !== null).assertTrue();
      const wasLight = lightBefore !== null;
      const targetThemeButton = await waitForText(driver, wasLight ? '深色' : '浅色', 3000);
      expect(targetThemeButton !== null).assertTrue();
      if (targetThemeButton !== null) {
        await targetThemeButton.click();
        const switched = await waitForText(driver, wasLight ? '当前使用深色界面' : '当前使用浅色界面', 3000);
        expect(switched !== null).assertTrue();
      }
      const restoreThemeButton = await waitForText(driver, wasLight ? '浅色' : '深色', 3000);
      expect(restoreThemeButton !== null).assertTrue();
      if (restoreThemeButton !== null) {
        await restoreThemeButton.click();
        const restored = await waitForText(driver, wasLight ? '当前使用浅色界面' : '当前使用深色界面', 3000);
        expect(restored !== null).assertTrue();
      }
      await driver.pressBack();

      const backHome = await waitForText(driver, '设置', 3000);
      expect(backHome !== null).assertTrue();
    });

    it('opensAddTokenMethods', 0, async () => {
      await launchApp();
      const driver = Driver.create();
      await driver.delayMs(1500);
      expect(await ensureHome(driver)).assertTrue();

      let add = await waitForText(driver, '添加令牌', 3000);
      if (add === null) {
        const library = await waitForText(driver, '令牌库', 3000);
        expect(library !== null).assertTrue();
        if (library === null) {
          return;
        }
        await library.click();
        add = await waitForText(driver, '添加', 3000);
      }

      expect(add !== null).assertTrue();
      if (add === null) {
        return;
      }
      await add.click();

      const manual = await waitForText(driver, '手动输入密钥', 3000);
      expect(manual !== null).assertTrue();
      const scan = await waitForText(driver, '扫描二维码', 3000);
      expect(scan !== null).assertTrue();

      const migration = await waitForText(driver, 'Google Authenticator 迁移', 3000);
      expect(migration !== null).assertTrue();
      if (migration === null) {
        return;
      }
      await migration.click();
      expect(await waitForText(driver, 'Google 迁移', 3000) !== null).assertTrue();
      expect(await waitForText(driver, '扫描迁移二维码', 3000) !== null).assertTrue();
      const homeButton = await waitForText(driver, '完成，返回首页', 3000);
      expect(homeButton !== null).assertTrue();
      if (homeButton === null) {
        return;
      }
      await homeButton.click();
      expect(await waitForText(driver, 'TOTP · 本地令牌库', 3000) !== null).assertTrue();
    });

    it('addsAndDeletesManualToken', 0, async () => {
      await launchApp();
      const driver = Driver.create();
      await driver.delayMs(1500);
      expect(await ensureHome(driver)).assertTrue();

      let add = await waitForText(driver, '添加令牌', 3000);
      if (add === null) {
        const library = await waitForText(driver, '令牌库', 3000);
        expect(library !== null).assertTrue();
        if (library === null) {
          return;
        }
        await library.click();
        add = await waitForText(driver, '添加', 3000);
      }
      expect(add !== null).assertTrue();
      if (add === null) {
        return;
      }
      await add.click();

      const manual = await waitForText(driver, '手动输入密钥', 3000);
      expect(manual !== null).assertTrue();
      if (manual === null) {
        return;
      }
      await manual.click();
      await driver.delayMs(500);

      const issuer = await waitForId(driver, 'manualIssuer', 3000);
      const name = await waitForId(driver, 'manualName', 3000);
      const secret = await waitForId(driver, 'manualSecret', 3000);
      expect(issuer !== null).assertTrue();
      expect(name !== null).assertTrue();
      expect(secret !== null).assertTrue();
      if (issuer === null || name === null || secret === null) {
        return;
      }

      const tokenName = `UI Token ${Date.now()}`;
      await issuer.click();
      await issuer.inputText('UI Test');
      await name.click();
      await name.inputText(tokenName);
      await secret.click();
      await secret.inputText('JBSWY3DPEHPK3PXP');
      await driver.pressBack();
      await driver.delayMs(400);

      const submit = await waitForText(driver, '继续', 3000);
      expect(submit !== null).assertTrue();
      if (submit === null) {
        return;
      }
      await submit.click();
      await driver.delayMs(1800);

      const saved = await waitForText(driver, tokenName, 3000);
      expect(saved !== null).assertTrue();
      const copy = await waitForText(driver, '复制验证码', 3000);
      expect(copy !== null).assertTrue();
      const backupReminder = await waitForTextContaining(driver, '建议前往设置导出加密备份', 3000);
      expect(backupReminder !== null).assertTrue();
      if (saved === null) {
        return;
      }

      const libraryButton = await waitForText(driver, '令牌库', 3000);
      expect(libraryButton !== null).assertTrue();
      if (libraryButton === null) {
        return;
      }
      await libraryButton.click();

      const search = await waitForId(driver, 'tokenSearch', 3000);
      expect(search !== null).assertTrue();
      if (search === null) {
        return;
      }
      await search.click();
      await search.inputText('zzzz-no-match');
      expect(await waitForText(driver, '没有匹配的令牌。', 3000) !== null).assertTrue();
      await driver.pressBack();
      await driver.delayMs(500);
      const clearSearch = await waitForId(driver, '__SearchField__CancelButton__tokenSearch', 3000);
      expect(clearSearch !== null).assertTrue();
      if (clearSearch === null) {
        return;
      }
      await clearSearch.click();
      expect(await waitForText(driver, '全部令牌', 3000) !== null).assertTrue();

      const addDuplicate = await waitForText(driver, '添加', 3000);
      expect(addDuplicate !== null).assertTrue();
      if (addDuplicate === null) {
        return;
      }
      await addDuplicate.click();
      const manualAgain = await waitForText(driver, '手动输入密钥', 3000);
      expect(manualAgain !== null).assertTrue();
      if (manualAgain === null) {
        return;
      }
      await manualAgain.click();
      await driver.delayMs(500);
      const issuerAgain = await waitForId(driver, 'manualIssuer', 3000);
      const nameAgain = await waitForId(driver, 'manualName', 3000);
      const secretAgain = await waitForId(driver, 'manualSecret', 3000);
      expect(issuerAgain !== null).assertTrue();
      expect(nameAgain !== null).assertTrue();
      expect(secretAgain !== null).assertTrue();
      if (issuerAgain === null || nameAgain === null || secretAgain === null) {
        return;
      }
      await issuerAgain.click();
      await issuerAgain.inputText('UI Test');
      await nameAgain.click();
      await nameAgain.inputText(tokenName);
      await secretAgain.click();
      await secretAgain.inputText('JBSWY3DPEHPK3PXP');
      await driver.pressBack();
      await driver.delayMs(400);
      const submitDuplicate = await waitForText(driver, '继续', 3000);
      expect(submitDuplicate !== null).assertTrue();
      if (submitDuplicate === null) {
        return;
      }
      await submitDuplicate.click();
      await driver.delayMs(1800);
      expect(await waitForTextContaining(driver, '跳过 1 枚重复令牌', 3000) !== null).assertTrue();

      const libraryAgain = await waitForText(driver, '令牌库', 3000);
      expect(libraryAgain !== null).assertTrue();
      if (libraryAgain === null) {
        return;
      }
      await libraryAgain.click();
      const listed = await waitForText(driver, tokenName, 3000);
      expect(listed !== null).assertTrue();
      if (listed === null) {
        return;
      }
      const matchedRows = await driver.findComponents(ON.text(tokenName));
      expect(matchedRows.length).assertEqual(1);
      await listed.click();

      expect(await waitForText(driver, '令牌详情', 3000) !== null).assertTrue();
      expect(await waitForText(driver, 'TOTP', 3000) !== null).assertTrue();
      expect(await waitForText(driver, 'SHA1', 3000) !== null).assertTrue();
      expect(await waitForText(driver, '6 位', 3000) !== null).assertTrue();
      expect(await waitForText(driver, '30 秒', 3000) !== null).assertTrue();

      const deleteButton = await waitForText(driver, '删除令牌', 3000);
      expect(deleteButton !== null).assertTrue();
      if (deleteButton === null) {
        return;
      }
      await deleteButton.click();
      const confirmDelete = await waitForText(driver, '删除', 3000);
      expect(confirmDelete !== null).assertTrue();
      if (confirmDelete === null) {
        return;
      }
      await confirmDelete.click();
      await driver.delayMs(1000);
      expect(await waitForText(driver, tokenName, 800)).assertEqual(null);
      await driver.pressBack();
      await driver.delayMs(800);
      expect(await waitForText(driver, tokenName, 800)).assertEqual(null);
    });

    it('addsAndDeletesOtpAuthLinkToken', 0, async () => {
      await launchApp();
      const driver = Driver.create();
      await driver.delayMs(1500);
      expect(await ensureHome(driver)).assertTrue();

      const add = await waitForText(driver, '添加令牌', 3000);
      expect(add !== null).assertTrue();
      if (add === null) {
        return;
      }
      await add.click();
      const manual = await waitForText(driver, '手动输入密钥', 3000);
      expect(manual !== null).assertTrue();
      if (manual === null) {
        return;
      }
      await manual.click();
      await driver.delayMs(500);

      const secret = await waitForId(driver, 'manualSecret', 3000);
      expect(secret !== null).assertTrue();
      if (secret === null) {
        return;
      }
      const tokenName = `UI Link ${Date.now()}`;
      const encodedName = tokenName.replace(' ', '%20');
      const uri = `otpauth://totp/UI%20Custom:${encodedName}?secret=JBSWY3DPEHPK3PXP&algorithm=SHA512&digits=8&period=60`;
      await secret.click();
      await secret.inputText(uri);
      await driver.pressBack();
      await driver.delayMs(400);

      const submit = await waitForText(driver, '继续', 3000);
      expect(submit !== null).assertTrue();
      if (submit === null) {
        return;
      }
      await submit.click();
      await driver.delayMs(800);

      expect(await waitForText(driver, '确认导入', 3000) !== null).assertTrue();
      expect(await waitForText(driver, `UI Custom · ${tokenName}`, 3000) !== null).assertTrue();
      const importButton = await waitForText(driver, '导入 1 枚令牌', 3000);
      expect(importButton !== null).assertTrue();
      if (importButton === null) {
        return;
      }
      await importButton.click();
      await driver.delayMs(1800);
      expect(await waitForText(driver, tokenName, 3000) !== null).assertTrue();
      expect(await waitForText(driver, 'TOTP · 60 秒周期', 3000) !== null).assertTrue();

      const libraryButton = await waitForText(driver, '令牌库', 3000);
      expect(libraryButton !== null).assertTrue();
      if (libraryButton === null) {
        return;
      }
      await libraryButton.click();
      const listed = await waitForText(driver, tokenName, 3000);
      expect(listed !== null).assertTrue();
      if (listed === null) {
        return;
      }
      await listed.click();

      expect(await waitForText(driver, 'SHA512', 3000) !== null).assertTrue();
      expect(await waitForText(driver, '8 位', 3000) !== null).assertTrue();
      expect(await waitForText(driver, '60 秒', 3000) !== null).assertTrue();

      const deleteButton = await waitForText(driver, '删除令牌', 3000);
      expect(deleteButton !== null).assertTrue();
      if (deleteButton === null) {
        return;
      }
      await deleteButton.click();
      const confirmDelete = await waitForText(driver, '删除', 3000);
      expect(confirmDelete !== null).assertTrue();
      if (confirmDelete === null) {
        return;
      }
      await confirmDelete.click();
      await driver.delayMs(1000);
      expect(await waitForText(driver, tokenName, 800)).assertEqual(null);
      await driver.pressBack();
      await driver.delayMs(800);
      expect(await waitForText(driver, tokenName, 800)).assertEqual(null);
    });

    it('importsEncryptedBackupAndDeletesToken', 0, async () => {
      await launchApp();
      const driver = Driver.create();
      await driver.delayMs(1500);
      expect(await ensureHome(driver)).assertTrue();

      const settings = await waitForText(driver, '设置', 5000);
      expect(settings !== null).assertTrue();
      if (settings === null) {
        return;
      }
      await settings.click();

      const importEntry = await waitForText(driver, '导入本地备份', 3000);
      expect(importEntry !== null).assertTrue();
      if (importEntry === null) {
        return;
      }
      await importEntry.click();

      const choose = await waitForText(driver, '选择备份文件', 3000);
      expect(choose !== null).assertTrue();
      if (choose === null) {
        return;
      }
      await choose.click();

      const downloads = await waitForText(driver, '下载', 5000);
      expect(downloads !== null).assertTrue();
      if (downloads === null) {
        return;
      }
      await downloads.click();
      const fixture = await waitForText(driver, BACKUP_FIXTURE_NAME, 5000);
      expect(fixture !== null).assertTrue();
      if (fixture === null) {
        return;
      }
      await fixture.click();
      expect(await waitForText(driver, '已选 1/1', 3000) !== null).assertTrue();
      const done = await waitForText(driver, '完成', 3000);
      expect(done !== null).assertTrue();
      if (done === null) {
        return;
      }
      await done.click();

      const firstDecrypt = await fillBackupPassword(driver, 'WrongBackupPassword2027');
      expect(firstDecrypt !== null).assertTrue();
      if (firstDecrypt === null) {
        return;
      }
      await firstDecrypt.click();
      expect(await waitForText(driver, '无法解密备份。请检查密码，或确认文件是否完整。', 5000) !== null).assertTrue();

      const decrypt = await fillBackupPassword(driver, BACKUP_FIXTURE_PASSWORD);
      expect(decrypt !== null).assertTrue();
      if (decrypt === null) {
        return;
      }
      await decrypt.click();
      await driver.delayMs(800);

      expect(await waitForText(driver, '确认导入', 3000) !== null).assertTrue();
      expect(await waitForText(driver, 'UI Backup · Imported Token', 3000) !== null).assertTrue();
      const importButton = await waitForText(driver, '导入 1 枚令牌', 3000);
      expect(importButton !== null).assertTrue();
      if (importButton === null) {
        return;
      }
      await importButton.click();
      await driver.delayMs(1800);
      expect(await waitForText(driver, 'Imported Token', 3000) !== null).assertTrue();

      const libraryButton = await waitForText(driver, '令牌库', 3000);
      expect(libraryButton !== null).assertTrue();
      if (libraryButton === null) {
        return;
      }
      await libraryButton.click();
      const listed = await waitForText(driver, 'Imported Token', 3000);
      expect(listed !== null).assertTrue();
      if (listed === null) {
        return;
      }
      await listed.click();
      expect(await waitForText(driver, 'SHA1', 3000) !== null).assertTrue();
      expect(await waitForText(driver, '6 位', 3000) !== null).assertTrue();
      expect(await waitForText(driver, '30 秒', 3000) !== null).assertTrue();

      const deleteButton = await waitForText(driver, '删除令牌', 3000);
      expect(deleteButton !== null).assertTrue();
      if (deleteButton === null) {
        return;
      }
      await deleteButton.click();
      const confirmDelete = await waitForText(driver, '删除', 3000);
      expect(confirmDelete !== null).assertTrue();
      if (confirmDelete === null) {
        return;
      }
      await confirmDelete.click();
      await driver.delayMs(1000);
      expect(await waitForText(driver, 'Imported Token', 800)).assertEqual(null);
      await driver.pressBack();
      await driver.delayMs(800);
      expect(await waitForText(driver, 'Imported Token', 800)).assertEqual(null);
    });

    it('rejectsInvalidManualSecret', 0, async () => {
      await launchApp();
      const driver = Driver.create();
      await driver.delayMs(1500);
      expect(await ensureHome(driver)).assertTrue();

      const add = await waitForText(driver, '添加令牌', 3000);
      expect(add !== null).assertTrue();
      if (add === null) {
        return;
      }
      await add.click();
      const manual = await waitForText(driver, '手动输入密钥', 3000);
      expect(manual !== null).assertTrue();
      if (manual === null) {
        return;
      }
      await manual.click();
      await driver.delayMs(500);

      const name = await waitForId(driver, 'manualName', 3000);
      const secret = await waitForId(driver, 'manualSecret', 3000);
      expect(name !== null).assertTrue();
      expect(secret !== null).assertTrue();
      if (name === null || secret === null) {
        return;
      }
      const invalidName = `UI Invalid ${Date.now()}`;
      await name.click();
      await name.inputText(invalidName);
      await secret.click();
      await secret.inputText('INVALID1');
      await driver.pressBack();
      await driver.delayMs(400);

      const submit = await waitForText(driver, '继续', 3000);
      expect(submit !== null).assertTrue();
      if (submit === null) {
        return;
      }
      await submit.click();
      await driver.delayMs(800);
      expect(await waitForText(driver, '请输入有效的 Base32 设置密钥。', 3000) !== null).assertTrue();

      const hotpSecret = await waitForId(driver, 'manualSecret', 3000);
      expect(hotpSecret !== null).assertTrue();
      if (hotpSecret === null) {
        return;
      }
      await hotpSecret.click();
      await hotpSecret.inputText('otpauth://hotp/Test?secret=JBSWY3DPEHPK3PXP&counter=1');
      await driver.pressBack();
      await driver.delayMs(400);
      const submitHotp = await waitForText(driver, '继续', 3000);
      expect(submitHotp !== null).assertTrue();
      if (submitHotp === null) {
        return;
      }
      await submitHotp.click();
      await driver.delayMs(800);
      expect(await waitForText(driver, '这个账户使用计数器验证码（HOTP）。请选择基于时间的验证码。', 3000) !== null).assertTrue();

      expect(await ensureHome(driver)).assertTrue();
      expect(await waitForText(driver, '还没有令牌', 3000) !== null).assertTrue();
      expect(await waitForText(driver, invalidName, 800)).assertEqual(null);
    });

    it('importsGoogleMigrationBatch', 0, async () => {
      await launchApp();
      const driver = Driver.create();
      await driver.delayMs(1500);
      expect(await ensureHome(driver)).assertTrue();

      const add = await waitForText(driver, '添加令牌', 3000);
      expect(add !== null).assertTrue();
      if (add === null) {
        return;
      }
      await add.click();
      const manual = await waitForText(driver, '手动输入密钥', 3000);
      expect(manual !== null).assertTrue();
      if (manual === null) {
        return;
      }
      await manual.click();
      await driver.delayMs(500);

      const secret = await waitForId(driver, 'manualSecret', 3000);
      expect(secret !== null).assertTrue();
      if (secret === null) {
        return;
      }
      await secret.click();
      await secret.inputText(GOOGLE_MIGRATION_URI);
      await driver.pressBack();
      await driver.delayMs(400);
      const submit = await waitForText(driver, '继续', 3000);
      expect(submit !== null).assertTrue();
      if (submit === null) {
        return;
      }
      await submit.click();
      await driver.delayMs(800);

      expect(await waitForText(driver, '确认导入', 3000) !== null).assertTrue();
      expect(await waitForText(driver, 'UI Migration · UI Migrated A', 3000) !== null).assertTrue();
      expect(await waitForText(driver, 'UI Migration · UI Migrated B', 3000) !== null).assertTrue();
      const importButton = await waitForText(driver, '导入 2 枚令牌', 3000);
      expect(importButton !== null).assertTrue();
      if (importButton === null) {
        return;
      }
      await importButton.click();
      await driver.delayMs(1800);
      expect(await waitForText(driver, 'UI Migrated A', 3000) !== null).assertTrue();
      expect(await waitForText(driver, 'UI Migrated B', 3000) !== null).assertTrue();

      const libraryButton = await waitForText(driver, '令牌库', 3000);
      expect(libraryButton !== null).assertTrue();
      if (libraryButton === null) {
        return;
      }
      await libraryButton.click();
      const first = await waitForText(driver, 'UI Migrated A', 3000);
      expect(first !== null).assertTrue();
      if (first === null) {
        return;
      }
      await first.click();
      expect(await waitForText(driver, 'SHA1', 3000) !== null).assertTrue();
      expect(await waitForText(driver, '6 位', 3000) !== null).assertTrue();

      const firstDelete = await waitForText(driver, '删除令牌', 3000);
      expect(firstDelete !== null).assertTrue();
      if (firstDelete === null) {
        return;
      }
      await firstDelete.click();
      const firstConfirm = await waitForText(driver, '删除', 3000);
      expect(firstConfirm !== null).assertTrue();
      if (firstConfirm === null) {
        return;
      }
      await firstConfirm.click();
      await driver.delayMs(1000);
      expect(await waitForText(driver, 'UI Migrated A', 800)).assertEqual(null);

      const second = await waitForText(driver, 'UI Migrated B', 3000);
      expect(second !== null).assertTrue();
      if (second === null) {
        return;
      }
      await second.click();
      expect(await waitForText(driver, 'SHA256', 3000) !== null).assertTrue();
      expect(await waitForText(driver, '8 位', 3000) !== null).assertTrue();

      const secondDelete = await waitForText(driver, '删除令牌', 3000);
      expect(secondDelete !== null).assertTrue();
      if (secondDelete === null) {
        return;
      }
      await secondDelete.click();
      const secondConfirm = await waitForText(driver, '删除', 3000);
      expect(secondConfirm !== null).assertTrue();
      if (secondConfirm === null) {
        return;
      }
      await secondConfirm.click();
      await driver.delayMs(1000);
      expect(await waitForText(driver, 'UI Migrated B', 800)).assertEqual(null);
      await driver.pressBack();
      await driver.delayMs(800);
      expect(await waitForText(driver, 'UI Migrated A', 800)).assertEqual(null);
      expect(await waitForText(driver, 'UI Migrated B', 800)).assertEqual(null);
    });
  });
}
