// MilkRecorder service worker: เปิดแอปได้แม้เน็ตไม่ดี (ข้อมูลยังต้องใช้เน็ตโหลดจาก Supabase)
const CACHE = 'milkrecorder-v33';
const SHELL = ['./', './index.html', './manifest.json', './icon-192.png', './icon-512.png', './icon-maskable-512.png', './apple-touch-icon.png'];
const CDN_HOSTS = ['cdn.jsdelivr.net', 'fonts.googleapis.com', 'fonts.gstatic.com'];

self.addEventListener('install', (e) => {
  e.waitUntil(caches.open(CACHE).then((c) => c.addAll(SHELL)).catch(() => {}));
  self.skipWaiting();
});

self.addEventListener('activate', (e) => {
  e.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener('fetch', (e) => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);

  // ไฟล์ของแอปเอง: เอาจากเน็ตก่อน (ได้เวอร์ชันล่าสุด) ถ้าไม่มีเน็ตใช้ที่ cache ไว้
  if (url.origin === self.location.origin) {
    e.respondWith(
      fetch(req)
        .then((res) => {
          if (res.ok) { const copy = res.clone(); caches.open(CACHE).then((c) => c.put(req, copy)); }
          return res;
        })
        .catch(() => caches.match(req).then((hit) => hit || (req.mode === 'navigate' ? caches.match('./index.html') : undefined)))
    );
    return;
  }

  // ไลบรารี/ฟอนต์จาก CDN: ใช้ cache ก่อน แล้วอัปเดตเบื้องหลัง
  if (CDN_HOSTS.includes(url.hostname)) {
    e.respondWith(
      caches.match(req).then((hit) => {
        const net = fetch(req)
          .then((res) => { if (res.ok || res.type === 'opaque') { const copy = res.clone(); caches.open(CACHE).then((c) => c.put(req, copy)); } return res; })
          .catch(() => hit);
        return hit || net;
      })
    );
  }
  // อย่างอื่น (เช่น Supabase API) ปล่อยให้เบราว์เซอร์จัดการตามปกติ
});

// แตะการแจ้งเตือนแล้วเปิดแอป
self.addEventListener('notificationclick', (e) => {
  e.notification.close();
  e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((list) => {
    for (const c of list) { if ('focus' in c) return c.focus(); }
    return self.clients.openWindow('./');
  }));
});

// Web Push จากเซิร์ฟเวอร์: เด้งเตือนได้แม้ปิดแอป
self.addEventListener('push', (e) => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch { d = { body: e.data && e.data.text() }; }
  const title = d.title || 'MilkRecorder', body = d.body || '';
  e.waitUntil((async () => {
    // กล่องเดียวเสมอ: ปิดกล่องเก่าก่อนแสดงอันใหม่ (iPhone ไม่แทนที่กล่องที่ tag เดียวกันให้เอง)
    const old = await self.registration.getNotifications();
    const hadStatus = old.some((n) => n.tag === 'milk-status' && n.data && n.data.sticky);
    // อัปเดตเงียบ ๆ ที่มาทุกนาที: ถ้ากล่องยังอยู่ ข้อมูลเหมือนเดิม และแสดงมายังไม่ถึง 10 นาที ไม่ต้องแสดงใหม่
    // (ถ้ากล่องหายเพราะถูกปัดทิ้ง จะแสดงกลับมาทันที)
    if (d.silent && d.key) {
      const cur = old.find((n) => n.tag === 'milk-status' && n.data && n.data.key === d.key);
      if (cur && Date.now() - (cur.data.shownAt || 0) < 9.5 * 60000) return;
    }
    old.forEach((n) => { if (n.data) n.data.sticky = null; n.close(); });
    const base = { body, icon: 'icon-192.png', badge: 'icon-192.png', tag: 'milk-status' };
    if (d.silent) {   // อัปเดตเงียบ ๆ (มื้อล่าสุด/ถัดไป)
      return self.registration.showNotification(title, { ...base, renotify: false, silent: true,
        requireInteraction: !!d.sticky, data: { url: './', sticky: { title, body }, key: d.key || null, shownAt: Date.now() } });
    }
    // เตือนล่วงหน้า/ถึงเวลา: กล่องเดียวกัน เปลี่ยนข้อความ + มีเสียง
    const keep = d.merge === true || hadStatus;
    return self.registration.showNotification(title, { ...base, renotify: true, vibrate: [300, 150, 300, 150, 300],
      requireInteraction: keep, data: keep ? { url: './', sticky: { title, body } } : { url: './' } });
  })());
});

// เผลอปัดกล่องทิ้ง: แจ้งเซิร์ฟเวอร์ให้ส่งกลับมาในรอบถัดไป (ภายใน 1 นาที) และลองแสดงกลับทันที
// (ปิดจริงได้ที่ 🔔 > โชว์ค้างบนจอล็อก)
const SB_URL = 'https://fmbympgecspgqtnazrbm.supabase.co';
const SB_KEY = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImZtYnltcGdlY3NwZ3F0bmF6cmJtIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NTA3NDkwOTksImV4cCI6MjA2NjMyNTA5OX0.rqOrNDNRTF7WnDS6utTTKfFoNZKPiMZV_ttqYzYCaJs';
self.addEventListener('notificationclose', (e) => {
  const n = e.notification, s = n.data && n.data.sticky;
  if (n.tag !== 'milk-status' || !s) return;
  e.waitUntil((async () => {
    // ถ้าเป็นการปิดเพื่อแทนที่ด้วยกล่องใหม่ (ไม่ใช่ผู้ใช้ปัด) จะมีกล่องใหม่ขึ้นมาแล้ว: ไม่ต้องทำอะไร
    await new Promise((r) => setTimeout(r, 1500));
    if ((await self.registration.getNotifications({ tag: 'milk-status' })).length) return;
    try {
      const sub = await self.registration.pushManager.getSubscription();
      if (sub) await fetch(`${SB_URL}/rest/v1/rpc/push_dismissed`, { method: 'POST',
        headers: { apikey: SB_KEY, Authorization: `Bearer ${SB_KEY}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ p_endpoint: sub.endpoint }) });
    } catch {}
    try {
      await self.registration.showNotification(s.title, { body: s.body, icon: 'icon-192.png', badge: 'icon-192.png', tag: 'milk-status',
        renotify: false, silent: true, requireInteraction: true, data: { ...n.data, shownAt: Date.now() } });
    } catch {}
  })());
});
