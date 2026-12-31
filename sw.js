// MilkRecorder service worker: เปิดแอปได้แม้เน็ตไม่ดี (ข้อมูลยังต้องใช้เน็ตโหลดจาก Supabase)
const CACHE = 'milkrecorder-v30';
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
    const base = { body, icon: 'icon-192.png', badge: 'icon-192.png' };
    if (d.silent) {   // แจ้งเตือนค้าง (มื้อล่าสุด/ถัดไป): แทนที่อันเดิมเงียบ ๆ
      return self.registration.showNotification(title, { ...base, tag: 'milk-status', renotify: false, silent: true,
        requireInteraction: !!d.sticky, data: { url: './', sticky: { title, body } } });
    }
    // เตือนล่วงหน้า/ถึงเวลา: ถ้ามีกล่องค้างอยู่ ใช้กล่องเดียวกัน (เปลี่ยนข้อความ + มีเสียง) ไม่ซ้อนเป็นอีกกล่อง
    const merge = d.merge === true || (await self.registration.getNotifications({ tag: 'milk-status' })).length > 0;
    return self.registration.showNotification(title, { ...base, tag: merge ? 'milk-status' : (d.tag || 'milk-reminder'),
      renotify: true, vibrate: [300, 150, 300, 150, 300], requireInteraction: merge,
      data: merge ? { url: './', sticky: { title, body } } : { url: './' } });
  })());
});

// เผลอปัดแจ้งเตือนค้างทิ้ง: แสดงกลับมาเงียบ ๆ (ปิดจริงได้ที่ 🔔 > โชว์ค้างบนจอล็อก)
self.addEventListener('notificationclose', (e) => {
  const n = e.notification, s = n.data && n.data.sticky;
  if (n.tag !== 'milk-status' || !s) return;
  e.waitUntil(self.registration.showNotification(s.title, {
    body: s.body, icon: 'icon-192.png', badge: 'icon-192.png', tag: 'milk-status', renotify: false, silent: true, requireInteraction: true, data: n.data,
  }));
});
