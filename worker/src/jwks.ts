import {
  createLocalJWKSet,
  errors,
  type JSONWebKeySet,
  type JWTVerifyGetKey,
} from "jose";
import type { Env, Fetch } from "./types";

const URL = "https://token.actions.githubusercontent.com/.well-known/jwks";
const KEY = "oidc-jwks";
const MINUTE_MS = 60 * 1000;
const FRESH_MS = 60 * MINUTE_MS;
const STALE_LIMIT_MS = 24 * FRESH_MS;
const MISS_COOLDOWN_MS = 5 * MINUTE_MS;
const TIMEOUT_MS = 10_000;

let lastFetch = -Infinity;

interface Stored {
  jwks: JSONWebKeySet;
  at: number;
}

async function fetchJwks(fetcher: Fetch): Promise<JSONWebKeySet> {
  const res = await fetcher(URL, { signal: AbortSignal.timeout(TIMEOUT_MS) });
  if (!res.ok) {
    throw new errors.JOSEError(`GitHub JWKS returned ${res.status}`);
  }
  return res.json<JSONWebKeySet>();
}

export function storedJwks(
  env: Env,
  fetcher: Fetch = fetch,
  now: () => number = Date.now,
): JWTVerifyGetKey {
  return async (header, token) => {
    const stored = await env.STATE.get<Stored>(KEY, "json");
    const age = stored ? now() - stored.at : Infinity;
    if (stored && age < FRESH_MS) {
      try {
        return await createLocalJWKSet(stored.jwks)(header, token);
      } catch (e) {
        const miss = e instanceof errors.JWKSNoMatchingKey;
        const since = now() - Math.max(stored.at, lastFetch);
        if (!miss || since < MISS_COOLDOWN_MS) throw e;
      }
    }
    let jwks: JSONWebKeySet;
    lastFetch = now();
    try {
      jwks = await fetchJwks(fetcher);
    } catch (e) {
      if (!stored || age > STALE_LIMIT_MS) throw e;
      return createLocalJWKSet(stored.jwks)(header, token);
    }
    const changed = JSON.stringify(jwks) !== JSON.stringify(stored?.jwks);
    if (changed || age >= FRESH_MS) {
      await env.STATE.put(KEY, JSON.stringify({ jwks, at: now() }));
    }
    return createLocalJWKSet(jwks)(header, token);
  };
}
