import { listAll, removeKeys, type Obj } from "./bucket";
import { projects } from "./projects";
import type { Env } from "./types";

const BRANCH_KEEP = 15;
const PR_KEEP = 5;
const PR_KEEP_MS = 14 * 86400_000;

interface Manifest {
  apps: { versions: { downloadURL: string }[] }[];
}

const isPr = (scope: string): boolean => /^pr-\d+$/.test(scope);

export function pruneDirs(objs: Obj[], now: number): string[] {
  const newest = new Map<string, { scope: string; time: number }>();
  for (const o of objs) {
    const parts = o.key.split("/");
    const scope = parts[2];
    if (scope === undefined || parts.length < 5) continue;
    const dir = parts.slice(0, 4).join("/") + "/";
    newest.set(dir, {
      scope,
      time: Math.max(newest.get(dir)?.time ?? 0, o.uploaded),
    });
  }
  const byScope = new Map<string, [string, number][]>();
  for (const [dir, { scope, time }] of newest) {
    byScope.set(scope, [...(byScope.get(scope) ?? []), [dir, time]]);
  }
  const doomed: string[] = [];
  for (const [scope, dirs] of byScope) {
    const newest = dirs.sort((a, b) => b[1] - a[1]);
    const extra = isPr(scope)
      ? newest.slice(PR_KEEP).filter(([, time]) => time < now - PR_KEEP_MS)
      : newest.slice(BRANCH_KEEP);
    doomed.push(...extra.map(([d]) => d));
  }
  return doomed;
}

export function orphanIpas(
  objs: Obj[],
  manifest: Manifest,
  channel: string,
): string[] {
  const listed = new Set(
    manifest.apps.flatMap((a) =>
      a.versions.map((v) => v.downloadURL.split("/").pop()),
    ),
  );
  return objs
    .filter(
      (o) =>
        o.key.startsWith(`altstore/${channel}/ci/`) &&
        !listed.has(o.key.split("/").pop()),
    )
    .map((o) => o.key);
}

export async function runPrune(env: Env, now: number): Promise<number> {
  let removed = 0;
  for (const p of projects(env)) {
    const objs = await listAll(env, `builds/${p.slug}/`);
    const dirs = pruneDirs(objs, now);
    const stale = objs
      .filter((o) => dirs.some((d) => o.key.startsWith(d)))
      .map((o) => o.key);
    removed += await removeKeys(env, stale);
    for (const channel of p.altstore) {
      const manifest = await env.BUCKET.get(`altstore/${channel}/apps.json`);
      if (!manifest) continue;
      const ipas = await listAll(env, `altstore/${channel}/ci/`);
      removed += await removeKeys(
        env,
        orphanIpas(ipas, await manifest.json<Manifest>(), channel),
      );
    }
  }
  return removed;
}
