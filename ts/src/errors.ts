/**
 * The named data error shared by the offline package loader (core.ts)
 * and the verified on-demand HTTP loader (fetch.ts). A separate module
 * so fetch.ts carries no Node-only imports: a browser bundle importing
 * `rhoella-cldr/fetch` must not pull in node:fs/node:crypto.
 */

/**
 * Raised for every way the sealed package can fail to serve: no data
 * source resolved, a missing manifest, an artifact outside the
 * manifest, a checksum or byte-size mismatch. The message names the
 * artifact and the remedy — wrong locale data must fail loudly, never
 * silently serve.
 */
export class CldrDataError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "CldrDataError";
  }
}
