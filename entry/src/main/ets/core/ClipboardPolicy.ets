const AUTO_CLEAR_MIN_API = 18;

export function canAutoClearClipboard(apiVersion: number): boolean {
  return apiVersion >= AUTO_CLEAR_MIN_API;
}

export function shouldClearClipboard(changeCount: number, baseline: number): boolean {
  return changeCount === baseline;
}

export function isClipboardClearDue(expiresAt: number, now: number): boolean {
  return now >= expiresAt;
}
