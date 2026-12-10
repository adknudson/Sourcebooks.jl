// The server hashes the evaluated source with the same FNV-1a 64-bit function.
// Keep the two implementations in step; a mismatch makes the client drop
// correct outputs.
const OFFSET_BASIS = 0xcbf29ce484222325n;
const PRIME = 0x100000001b3n;
const MASK = 0xffffffffffffffffn;

/**
 * Return the FNV-1a 64-bit hash of the UTF-8 bytes of `text`, as 16 lowercase
 * hex characters.
 *
 * @param {string} text
 * @returns {string}
 */
export function sourceHash(text) {
  const bytes = new TextEncoder().encode(String(text ?? ""));
  let hash = OFFSET_BASIS;
  for (const byte of bytes) {
    hash = ((hash ^ BigInt(byte)) * PRIME) & MASK;
  }
  return hash.toString(16).padStart(16, "0");
}
