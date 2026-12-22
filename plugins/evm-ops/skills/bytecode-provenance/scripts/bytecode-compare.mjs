#!/usr/bin/env node
/**
 * Compare deployed runtime code with a Foundry or solc artifact, byte by byte. Read only.
 *
 *   RPC_URL=<rpc> node bytecode-compare.mjs <artifact.json> <address> [--block <n>]
 *   node bytecode-compare.mjs <artifact.json> --code <file with 0x hex runtime>
 *
 * Result (stdout JSON, one object):
 *   EXACT                every byte equal, with the artifact's immutable ranges masked; the
 *                        on-chain immutable values are decoded and reported.
 *   MATCH-EXCL-METADATA  executable equal; only embedded CBOR IPFS metadata hashes differ
 *                        (top-level trailer and nested child code). Say so in the record.
 *   MISMATCH             anything else: length, or a byte outside immutables and metadata.
 * The solc version bytes in the trailer are never masked. Unlinked libraries are refused.
 *
 * No dependencies: Node 18+ (global fetch). The RPC URL comes from the environment only and is
 * never printed. Exit 0 EXACT or MATCH-EXCL-METADATA, 1 MISMATCH, 2 usage or read error.
 */
import { readFileSync } from 'node:fs';

const die = (m) => {
  console.error(`bytecode-compare: ${m}`);
  process.exit(2);
};

const args = process.argv.slice(2);
const flag = (n) => {
  const i = args.indexOf(n);
  return i >= 0 ? args.splice(i, 2)[1] : undefined;
};
const codeFile = flag('--code');
const block = flag('--block');
const [artifactPath, address] = args;
if (!artifactPath || (!address && !codeFile))
  die('usage: RPC_URL=<rpc> bytecode-compare.mjs <artifact.json> <address> [--block n] | <artifact.json> --code <file>');

const artifact = JSON.parse(readFileSync(artifactPath, 'utf8'));
const deployed = artifact.deployedBytecode ?? artifact.evm?.deployedBytecode;
if (!deployed?.object) die('the artifact has no deployedBytecode.object');
const local = deployed.object.replace(/^0x/, '').toLowerCase();
if (local.includes('__$')) die('the artifact has unlinked library placeholders: link it first');

async function rpc(method, params) {
  const url = process.env.RPC_URL || die('set RPC_URL in the environment');
  const r = await fetch(url, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, params }),
  });
  const j = await r.json();
  if (j.error) die(`${method}: ${j.error.message}`);
  return j.result;
}

const onchain = (
  codeFile
    ? readFileSync(codeFile, 'utf8').trim()
    : await rpc('eth_getCode', [address, block ? `0x${BigInt(block).toString(16)}` : 'latest'])
)
  .replace(/^0x/, '')
  .toLowerCase();
if (onchain.length === 0) die('no code at that address (EOA, self-destructed, or wrong chain)');

const immutables = Object.entries(deployed.immutableReferences ?? {});
const maskRanges = (hex, ranges) => {
  const c = [...hex];
  for (const { start, length } of ranges)
    for (let i = start * 2; i < (start + length) * 2 && i < c.length; i++) c[i] = '0';
  return c.join('');
};
// CBOR map {"ipfs": bytes(34)} = a2 64 'ipfs' 58 22 <0x1220 + 32 bytes>; also as the first entry of a
// longer map (a3/a4...). Mask only the 34-byte multihash, never the "solc" version that follows.
const IPFS = /(a[2-5]64697066735822)([0-9a-f]{68})/g;
const maskMeta = (hex) => hex.replace(IPFS, (_m, p, h) => p + '0'.repeat(h.length));
const metaHashes = (hex) => [...hex.matchAll(IPFS)].map((m) => `0x${m[2]}`);
const solcVersion = (hex) => {
  const m = hex.match(/64736f6c6343([0-9a-f]{6})0033$/);
  return m ? m[1].match(/../g).map((b) => parseInt(b, 16)).join('.') : null;
};

const out = {
  address: address ?? null,
  artifact: artifactPath,
  sizeOnchain: onchain.length / 2,
  sizeArtifact: local.length / 2,
  solcOnchain: solcVersion(onchain),
  solcArtifact: solcVersion(local),
};

const firstLast = (a, b) => {
  let f = -1;
  let l = -1;
  for (let i = 0; i < Math.min(a.length, b.length); i += 2)
    if (a.slice(i, i + 2) !== b.slice(i, i + 2)) {
      if (f < 0) f = i / 2;
      l = i / 2;
    }
  return { firstDiffByte: f, lastDiffByte: l };
};

let result;
if (onchain.length !== local.length) {
  result = { result: 'MISMATCH', detail: 'length differs', ...firstLast(onchain, local) };
} else {
  const ranges = immutables.flatMap(([, r]) => r);
  const a = maskRanges(onchain, ranges);
  const b = maskRanges(local, ranges);
  const values = {};
  const inconsistent = [];
  for (const [id, refs] of immutables) {
    const vs = new Set(refs.map(({ start, length }) => onchain.slice(start * 2, (start + length) * 2)));
    values[id] = [...vs].map((v) => `0x${v}`);
    if (vs.size > 1) inconsistent.push(id);
  }
  if (a === b) result = { result: 'EXACT' };
  else if (maskMeta(a) === maskMeta(b))
    result = {
      result: 'MATCH-EXCL-METADATA',
      metadataOnchain: metaHashes(onchain),
      metadataArtifact: metaHashes(local),
    };
  else result = { result: 'MISMATCH', detail: 'byte outside immutables and metadata', ...firstLast(a, b) };
  result.immutables = values;
  if (inconsistent.length) {
    result.result = 'MISMATCH';
    result.detail = `immutable id(s) ${inconsistent.join(',')} hold different values at different references`;
  }
}
console.log(JSON.stringify({ ...out, ...result }, null, 1));
process.exit(result.result === 'MISMATCH' ? 1 : 0);
