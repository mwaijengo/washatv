/**
 * Decrypts stream details that PHP / HTML gateway pages hide behind a base64 XOR.
 * Mirrors the Dart GatewayStreamExtractor the phone used before playback moved to the API.
 */

export type GatewayExtracted = {
  streamUrl: string;
  licenseUrl: string;
  authToken: string;
  clearKey: string;
};

const STREAM_FIELDS = [
  'encryptedMpd',
  'encryptedStream',
  'encryptedUrl',
  'encryptedHls',
  'encryptedDash',
  'encryptedManifest',
  'encryptedPayload',
];
const LICENSE_FIELDS = [
  'encryptedLicense',
  'encryptedLicence',
  'encryptedDrm',
  'encryptedWidevine',
  'encryptedLicenseUrl',
];
const TOKEN_FIELDS = ['encryptedToken', 'encryptedAuth', 'encryptedAuthToken'];
const KEY_FIELDS = ['keyPart', 'key', 'xorKey', 'decryptKey'];
const CLEAR_KEY_FIELDS = ['encryptedClearKey', 'encryptedClearKeys', 'encryptedKeys'];
export const V2_CONFIG_KEY = 'C9aK2t8wS5m1vTvN3uR7hD4tV8s6c2b1x0y9z8w7v6u5t4s3r2q1';

export type PlayerHandshakeConfig = {
  channelId: string | number;
  packageName: string;
  challengeId: string;
  challengeExp: number | string;
  challengeSig: string;
  hsToken: string;
};

export function xorDecrypt(encoded: string, key: string): string {
  if (!encoded || !key) return '';
  try {
    const raw = Buffer.from(encoded, 'base64');
    const out = Buffer.alloc(raw.length);
    for (let i = 0; i < raw.length; i++) out[i] = raw[i]! ^ key.charCodeAt(i % key.length);
    return out.toString('utf8').trim();
  } catch {
    return '';
  }
}

function escapeRegExp(text: string): string {
  return text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

function pickQuoted(html: string, names: string[]): string | null {
  for (const name of names) {
    const n = escapeRegExp(name);
    const patterns = [
      new RegExp(`${n}[\\s=:]+"([^"]+)"`, 'i'),
      new RegExp(`${n}[\\s=:]+'([^']+)'`, 'i'),
      new RegExp(`["']${n}["']\\s*:\\s*"([^"]+)"`, 'i'),
      new RegExp(`["']${n}["']\\s*:\\s*'([^']+)'`, 'i'),
      new RegExp(`${n}\\s*=\\s*\`([^\`]+)\``, 'i'),
    ];
    for (const re of patterns) {
      const value = re.exec(html)?.[1]?.trim();
      if (value) return value;
    }
  }
  return null;
}

function decryptFirst(html: string, names: string[], key: string): string {
  for (const name of names) {
    const enc = pickQuoted(html, [name]);
    if (!enc) continue;
    const plain = xorDecrypt(enc, key);
    if (plain) return plain;
  }
  return '';
}

function inlineLicenseUrl(html: string): string {
  const patterns = [
    /['"]com\.widevine\.alpha['"]\s*:\s*['"](https?:\/\/[^'"]+)['"]/i,
    /['"]com\.widevine['"]\s*:\s*['"](https?:\/\/[^'"]+)['"]/i,
    /licenseUrl\s*:\s*['"](https?:\/\/[^'"]+)['"]/i,
    /Lic_?url\s*=\s*['"](https?:\/\/[^'"]+)['"]/i,
    /(https?:\/\/[^\s"'<>]*(?:license|widevine|RightsManager|AcquireLicense|\/wv\/|\/drm\/)[^\s"'<>]*)/i,
  ];
  for (const re of patterns) {
    const url = re.exec(html)?.[1]?.trim() ?? '';
    const lower = url.toLowerCase();
    if (lower.startsWith('http') && !lower.includes('.js') && !lower.includes('.css')) return url;
  }
  return '';
}

export function decodePlayerConfig(html: string): Record<string, unknown> | null {
  const v2 = /(?:window\.)?__PLAYER_CONFIG__\s*=\s*["']([^"']+)["']/.exec(html)?.[1];
  if (!v2) return null;
  try {
    const parsed = JSON.parse(xorDecrypt(v2, V2_CONFIG_KEY)) as unknown;
    return parsed && typeof parsed === 'object' && !Array.isArray(parsed)
      ? (parsed as Record<string, unknown>)
      : null;
  } catch {
    return null;
  }
}

export function extractHandshakeConfig(html: string): PlayerHandshakeConfig | null {
  const config = decodePlayerConfig(html);
  if (!config) return null;
  const challengeId = typeof config.challengeId === 'string' ? config.challengeId.trim() : '';
  const challengeSig = typeof config.challengeSig === 'string' ? config.challengeSig.trim() : '';
  const channelId = config.channelId;
  if (!challengeId || !challengeSig || (typeof channelId !== 'string' && typeof channelId !== 'number')) {
    return null;
  }
  return {
    channelId,
    packageName: typeof config.packageName === 'string' && config.packageName.trim() ? config.packageName.trim() : 'com.washatv',
    challengeId,
    challengeExp: typeof config.challengeExp === 'number' || typeof config.challengeExp === 'string' ? config.challengeExp : 0,
    challengeSig,
    hsToken: typeof config.hsToken === 'string' ? config.hsToken.trim() : '',
  };
}

/** Returns the decrypted stream, or null when the page carries no encrypted fields. */
export function extractGatewayStream(html: string): GatewayExtracted | null {
  if (!html) return null;
  const trimmed = html.trim().toLowerCase();
  if (trimmed === 'blocked' || (html.length < 200 && trimmed.includes('blocked'))) return null;

  const config = decodePlayerConfig(html);
  if (config) {
    const keyPart = typeof config.keyPart === 'string' ? config.keyPart : '';
    const payload = typeof config.payload === 'string' ? config.payload : '';
    const keys = typeof config.keys === 'string' ? config.keys : '';
    const licenseEnc = typeof config.licenseUrl === 'string' ? config.licenseUrl : '';
    const tokenEnc = typeof config.authToken === 'string' ? config.authToken : '';
    const streamUrl = payload && keyPart ? xorDecrypt(payload, keyPart) : '';
    if (streamUrl) {
      return {
        streamUrl,
        licenseUrl: licenseEnc && keyPart ? xorDecrypt(licenseEnc, keyPart) : '',
        authToken: tokenEnc && keyPart ? xorDecrypt(tokenEnc, keyPart) : '',
        clearKey: keys && keyPart ? xorDecrypt(keys, keyPart) : '',
      };
    }
  }

  const keyPart = pickQuoted(html, KEY_FIELDS);
  if (keyPart) {
    const streamUrl = decryptFirst(html, STREAM_FIELDS, keyPart);
    if (streamUrl.toLowerCase().startsWith('http')) {
      return {
        streamUrl,
        licenseUrl: decryptFirst(html, LICENSE_FIELDS, keyPart),
        authToken: decryptFirst(html, TOKEN_FIELDS, keyPart),
        clearKey: decryptFirst(html, CLEAR_KEY_FIELDS, keyPart),
      };
    }
  }
  return null;
}

/** DRM details for a page whose stream address is already known. */
export function extractInlineDrm(html: string): { licenseUrl: string; authToken: string } {
  let authToken = '';
  for (const name of TOKEN_FIELDS) {
    const value = pickQuoted(html, [name]);
    if (value && !value.includes('=')) {
      authToken = value;
      break;
    }
  }
  return { licenseUrl: inlineLicenseUrl(html), authToken };
}
