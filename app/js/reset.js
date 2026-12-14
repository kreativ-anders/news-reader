// INFO: "Reset this device" when the browser can no longer open the storage of News (a damaged profile): delete what
//       JavaScript still can, then /api/reset (api/index.php) makes the browser delete the rest itself through
//       Clear-Site-Data and leads back to the app. The browser objects come in as arguments, so the steps run in tests.

export const STEP_MS = 2000;

// INFO: each step may throw, reject or never settle in a damaged profile – none of them may keep the user stuck
export async function resetStorage({ dbName, indexedDB, caches, serviceWorker, location }, stepMs = STEP_MS) {
  const step = (fn) => Promise.race([Promise.resolve().then(fn).catch(() => {}), new Promise((r) => setTimeout(r, stepMs))]);
  await step(() => new Promise((r) => { const q = indexedDB.deleteDatabase(dbName); q.onsuccess = q.onerror = q.onblocked = r; }));
  await step(async () => Promise.all((await caches.keys()).map((k) => caches.delete(k))));
  await step(async () => Promise.all((await serviceWorker.getRegistrations()).map((r) => r.unregister())));
  location.replace(new URL('../api/reset', location.href).href);
}
