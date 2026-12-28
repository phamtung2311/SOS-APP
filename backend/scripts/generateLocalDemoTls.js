import { execFileSync } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const DEFAULT_OUT_DIR = path.resolve(__dirname, '..', '.tls-demo');

export function resolveOpenSslBinary() {
  const candidates = [
    process.env.OPENSSL_BIN,
    'openssl',
    'C:\\Program Files\\Git\\usr\\bin\\openssl.exe',
    'C:\\Program Files\\OpenSSL-Win64\\bin\\openssl.exe',
  ].filter(Boolean);

  for (const bin of candidates) {
    try {
      execFileSync(bin, ['version'], { stdio: 'ignore' });
      return bin;
    } catch {
      // try next candidate
    }
  }
  throw new Error(
    'OpenSSL binary not found. Install Git for Windows or OpenSSL, or set OPENSSL_BIN.',
  );
}

export function computeSpkiSha256Base64FromPem(certPem) {
  const x509 = new crypto.X509Certificate(certPem);
  const spkiDer = x509.publicKey.export({ type: 'spki', format: 'der' });
  return crypto.createHash('sha256').update(spkiDer).digest('base64');
}

export function computeCertDerSha256Base64FromPem(certPem) {
  const x509 = new crypto.X509Certificate(certPem);
  return crypto.createHash('sha256').update(x509.raw).digest('base64');
}

function runOpenSsl(opensslBin, args) {
  execFileSync(opensslBin, args, { stdio: 'pipe' });
}

function generateCa(opensslBin, dir, prefix, commonName) {
  const keyPath = path.join(dir, `${prefix}.key.pem`);
  const certPath = path.join(dir, `${prefix}.cert.pem`);
  const extCfgPath = path.join(dir, `${prefix}.cnf`);

  fs.writeFileSync(
    extCfgPath,
    [
      '[req]',
      'distinguished_name = dn',
      'x509_extensions = v3_ca',
      'prompt = no',
      '[dn]',
      `CN = ${commonName}`,
      'O = SOS-APP Local Lab Only (NON-PRODUCTION)',
      '[v3_ca]',
      'subjectKeyIdentifier = hash',
      'authorityKeyIdentifier = keyid:always,issuer',
      'basicConstraints = critical, CA:true, pathlen:0',
      'keyUsage = critical, digitalSignature, cRLSign, keyCertSign',
    ].join('\n'),
    'utf8',
  );

  runOpenSsl(opensslBin, [
    'req',
    '-x509',
    '-newkey',
    'rsa:2048',
    '-nodes',
    '-keyout',
    keyPath,
    '-out',
    certPath,
    '-sha256',
    '-days',
    '365',
    '-config',
    extCfgPath,
    '-extensions',
    'v3_ca',
  ]);

  fs.rmSync(extCfgPath, { force: true });
  return { keyPath, certPath };
}

function generateSignedLeaf(
  opensslBin,
  dir,
  { name, caKeyPath, caCertPath, commonName, subjectAltName, days = 365 },
) {
  const keyPath = path.join(dir, `${name}.key.pem`);
  const csrPath = path.join(dir, `${name}.csr.pem`);
  const certPath = path.join(dir, `${name}.cert.pem`);
  const extPath = path.join(dir, `${name}.ext.cnf`);

  runOpenSsl(opensslBin, [
    'req',
    '-newkey',
    'rsa:2048',
    '-nodes',
    '-keyout',
    keyPath,
    '-out',
    csrPath,
    '-subj',
    `/O=SOS-APP Local Demo (NON-PRODUCTION)/CN=${commonName}`,
  ]);

  fs.writeFileSync(
    extPath,
    [
      'basicConstraints = critical, CA:false',
      'keyUsage = critical, digitalSignature, keyEncipherment',
      'extendedKeyUsage = serverAuth',
      `subjectAltName = ${subjectAltName}`,
    ].join('\n'),
    'utf8',
  );

  runOpenSsl(opensslBin, [
    'x509',
    '-req',
    '-in',
    csrPath,
    '-CA',
    caCertPath,
    '-CAkey',
    caKeyPath,
    '-CAcreateserial',
    '-out',
    certPath,
    '-days',
    String(days),
    '-sha256',
    '-extfile',
    extPath,
  ]);

  fs.rmSync(csrPath, { force: true });
  fs.rmSync(extPath, { force: true });
  return { keyPath, certPath };
}

export function generateLocalDemoTlsBundle(outDir = DEFAULT_OUT_DIR) {
  const opensslBin = resolveOpenSslBinary();
  fs.mkdirSync(outDir, { recursive: true });

  const demoCa = generateCa(
    opensslBin,
    outDir,
    'demo-ca',
    'SOS-APP Local Demo Root CA (DO NOT USE IN PRODUCTION)',
  );

  const localSan = 'DNS:localhost,IP:127.0.0.1,IP:10.0.2.2';

  const primaryServer = generateSignedLeaf(opensslBin, outDir, {
    name: 'server-primary',
    caKeyPath: demoCa.keyPath,
    caCertPath: demoCa.certPath,
    commonName: '127.0.0.1',
    subjectAltName: localSan,
  });

  const backupServer = generateSignedLeaf(opensslBin, outDir, {
    name: 'server-backup',
    caKeyPath: demoCa.keyPath,
    caCertPath: demoCa.certPath,
    commonName: '127.0.0.1',
    subjectAltName: localSan,
  });

  const wrongHostServer = generateSignedLeaf(opensslBin, outDir, {
    name: 'server-wrong-host',
    caKeyPath: demoCa.keyPath,
    caCertPath: demoCa.certPath,
    commonName: 'wrong-host.invalid',
    subjectAltName: 'DNS:wrong-host.invalid',
  });

  const rogueCa = generateCa(
    opensslBin,
    outDir,
    'rogue-ca',
    'Rogue Untrusted MITM CA (TEST ONLY)',
  );

  const rogueUntrustedServer = generateSignedLeaf(opensslBin, outDir, {
    name: 'rogue-untrusted',
    caKeyPath: rogueCa.keyPath,
    caCertPath: rogueCa.certPath,
    commonName: '127.0.0.1',
    subjectAltName: localSan,
  });

  // Mô phỏng chứng chỉ giả mạo vượt qua được CA (ví dụ thiết bị cài CA lạ) nhưng KHÁC khóa ghim (Pin Mismatch)
  const rogueTrustedCaWrongPinServer = generateSignedLeaf(opensslBin, outDir, {
    name: 'server-unpinned-mitm',
    caKeyPath: demoCa.keyPath,
    caCertPath: demoCa.certPath,
    commonName: '127.0.0.1',
    subjectAltName: localSan,
  });

  const caPem = fs.readFileSync(demoCa.certPath, 'utf8');
  const primaryPem = fs.readFileSync(primaryServer.certPath, 'utf8');
  const backupPem = fs.readFileSync(backupServer.certPath, 'utf8');
  const mitmPem = fs.readFileSync(rogueTrustedCaWrongPinServer.certPath, 'utf8');

  const manifest = {
    generatedAt: new Date().toISOString(),
    notice: 'LOCAL DEMO / TEST ONLY — SEPARATE FROM PRODUCTION — NEVER COMMIT PRIVATE KEYS',
    outDir,
    caCertPath: demoCa.certPath,
    caPemBase64: Buffer.from(caPem, 'utf8').toString('base64'),
    primary: {
      keyPath: primaryServer.keyPath,
      certPath: primaryServer.certPath,
      spkiSha256Base64: computeSpkiSha256Base64FromPem(primaryPem),
      certDerSha256Base64: computeCertDerSha256Base64FromPem(primaryPem),
    },
    backup: {
      keyPath: backupServer.keyPath,
      certPath: backupServer.certPath,
      spkiSha256Base64: computeSpkiSha256Base64FromPem(backupPem),
      certDerSha256Base64: computeCertDerSha256Base64FromPem(backupPem),
    },
    wrongHost: {
      keyPath: wrongHostServer.keyPath,
      certPath: wrongHostServer.certPath,
    },
    rogueUntrusted: {
      caCertPath: rogueCa.certPath,
      keyPath: rogueUntrustedServer.keyPath,
      certPath: rogueUntrustedServer.certPath,
    },
    rogueWrongPin: {
      keyPath: rogueTrustedCaWrongPinServer.keyPath,
      certPath: rogueTrustedCaWrongPinServer.certPath,
      spkiSha256Base64: computeSpkiSha256Base64FromPem(mitmPem),
    },
  };

  const manifestPath = path.join(outDir, 'demo-pins.json');
  fs.writeFileSync(manifestPath, JSON.stringify(manifest, null, 2), 'utf8');
  return manifest;
}

if (path.resolve(process.argv[1] ?? '') === __filename) {
  const manifest = generateLocalDemoTlsBundle();
  const pinArg = `127.0.0.1=${manifest.primary.spkiSha256Base64}|${manifest.backup.spkiSha256Base64},10.0.2.2=${manifest.primary.spkiSha256Base64}|${manifest.backup.spkiSha256Base64}`;
  console.log('=== SOS-APP LOCAL HTTPS + CERTIFICATE PINNING DEMO BUNDLE GENERATED ===');
  console.log(`Directory (git-ignored): ${manifest.outDir}`);
  console.log(`Primary SPKI Pin (SHA-256): ${manifest.primary.spkiSha256Base64}`);
  console.log(`Backup  SPKI Pin (SHA-256): ${manifest.backup.spkiSha256Base64}`);
  console.log('\n[1] PowerShell — Start Backend HTTPS Demo on port 3443 (keeps HTTP :3001 untouched):');
  console.log(
    `$env:NODE_ENV='development'; $env:PORT='3443'; $env:ALLOW_DEMO_AUTH='true'; ` +
      `$env:HTTPS_KEY_PATH='${manifest.primary.keyPath}'; ` +
      `$env:HTTPS_CERT_PATH='${manifest.primary.certPath}'; ` +
      `node src/server.js`,
  );
  console.log('\n[2] PowerShell — Run Flutter with HTTPS + Primary/Backup Certificate Pinning:');
  console.log(
    `flutter run --dart-define=ALLOW_DEMO_AUTH=true ` +
      `--dart-define=API_BASE_URL=https://127.0.0.1:3443 ` +
      `--dart-define=REQUIRE_CERT_PINNING=true ` +
      `--dart-define=TLS_CERT_PINS="${pinArg}" ` +
      `--dart-define=DEMO_TLS_CA_PEM_B64="${manifest.caPemBase64}"`,
  );
}
