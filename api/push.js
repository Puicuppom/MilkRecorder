// MilkRecorder: ส่ง Web Push เตือนมื้อนม
// Supabase (pg_cron) เรียก endpoint นี้ทุก 1 นาที พร้อม header x-cron-secret
// ตัวเลือกว่าใครต้องได้แจ้งเตือนอยู่ในฟังก์ชัน push_due() ของ Supabase (ดู supabase-push.sql)
const webpush = require('web-push');

const SUPABASE_URL = 'https://fmbympgecspgqtnazrbm.supabase.co';
const SUPABASE_ANON_KEY = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImZtYnltcGdlY3NwZ3F0bmF6cmJtIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NTA3NDkwOTksImV4cCI6MjA2NjMyNTA5OX0.rqOrNDNRTF7WnDS6utTTKfFoNZKPiMZV_ttqYzYCaJs';
const VAPID_PUBLIC = 'BOHPc_7UxrG2almnQ1hCecYR0BQIeI1onMO7ugSoTtJdjLnVpdQwdWgGHRknMqhV7NCofOUby3ygruFXg1xs7uQ';

const rpc = async (fn, body) => {
  const r = await fetch(`${SUPABASE_URL}/rest/v1/rpc/${fn}`, {
    method: 'POST',
    headers: { apikey: SUPABASE_ANON_KEY, Authorization: `Bearer ${SUPABASE_ANON_KEY}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });
  if (!r.ok) throw new Error(`${fn}: ${r.status} ${await r.text()}`);
  return r.json();
};

const hm = (iso) => new Date(iso).toLocaleTimeString('th-TH', { timeZone: 'Asia/Bangkok', hour: '2-digit', minute: '2-digit', hour12: false });

// นับถอยหลังในหัวข้อ เช่น " · อีก 1 ชม. 20 น."
function leftText(due) {   // สั้น ๆ ให้หัวข้อไม่โดนตัด เช่น " · อีก 1:15" หรือ " · อีก 25 น."
  const m = Math.round((new Date(due) - Date.now()) / 60000);
  if (m <= 0) return ' · ถึงเวลาแล้ว';
  return m >= 60 ? ` · อีก ${Math.floor(m / 60)}:${String(m % 60).padStart(2, '0')}` : ` · อีก ${m} น.`;
}

function message(it) {
  const type = it.note === 'นมแม่' || it.note === 'นมผง' ? it.note : '';
  const lastLine0 = `ล่าสุด ${hm(it.last)} · ${type ? type + ' ' : ''}${Number(it.amount)} oz`;
  if (it.kind === 'status') {   // ส่งซ้ำเงียบ ๆ: ข้อความตามช่วงเวลา (ปกติ / ใกล้ถึง / ถึงเวลาแล้ว)
    // iPhone: เด้งครั้งเดียวตอนบันทึกมื้อ ไม่มีนับถอยหลัง (ไม่อัปเดตตามมา)
    if (String(it.endpoint).startsWith('https://web.push.apple.com/')) return { title: `🍼 มื้อถัดไป ${hm(it.due)}`, body: lastLine0, tag: 'milk-status', silent: true, sticky: true };
    const left = (new Date(it.due) - Date.now()) / 60000;
    const key = `${it.last}|${it.amount}|${it.note}|${left <= 0 ? 'due' : it.lead && left <= it.lead ? 'pre' : 'n'}`;
    if (left <= 0) return { title: '🍼 ถึงเวลากินนมแล้ว!', body: `ถัดไป ${hm(it.due)}\n${lastLine0}`, tag: 'milk-status', silent: true, sticky: true, key };
    if (it.lead && left <= it.lead) return { title: '🍼 ใกล้ถึงเวลากินนมแล้ว!', body: `ถัดไป ${hm(it.due)}\n${lastLine0}`, tag: 'milk-status', silent: true, sticky: true, key };
    return { title: `🍼 ถัดไป ${hm(it.due)}${leftText(it.due)}`, body: lastLine0, tag: 'milk-status', silent: true, sticky: true, key };
  }
  const lastLine = `ล่าสุด ${hm(it.last)} · ${type ? type + ' ' : ''}${Number(it.amount)} oz`;
  if (it.kind === 'test') {   // ทดสอบ: หน้าตาเหมือนแจ้งเตือนจริง (ถ้ายังไม่มีบันทึก ใช้เวลาตอนนี้แทน)
    it = { ...it, last: it.last || new Date().toISOString(), due: it.due || new Date(Date.now() + (it.every || 120) * 60000).toISOString(), amount: it.amount || 0 };
    return { title: '🍼 ใกล้ถึงเวลากินนมแล้ว!', body: `ถัดไป ${hm(it.due)}\nล่าสุด ${hm(it.last)} · ${type ? type + ' ' : ''}${Number(it.amount)} oz`, tag: 'milk-status' };
  }
  const body = `ถัดไป ${hm(it.due)}\n${lastLine}`;
  const merge = it.status === true;   // เปิดกล่องค้างไว้: ใช้กล่องเดียวกัน (มีเสียง)
  if (it.kind === 'pre') return { title: '🍼 ใกล้ถึงเวลากินนมแล้ว!', body, tag: 'milk-status', merge };
  return { title: '🍼 ถึงเวลากินนมแล้ว!', body, tag: 'milk-status', merge };
}

module.exports = async (req, res) => {
  const secret = req.headers['x-cron-secret'];
  if (!secret) return res.status(401).json({ error: 'missing secret' });
  try {
    const data = await rpc('push_due', { p_secret: secret });
    if (!data || !data.vapid_private) return res.status(401).json({ error: 'bad secret' });
    webpush.setVapidDetails('https://milkrecorder.vercel.app', VAPID_PUBLIC, data.vapid_private);
    const gone = [], failed = [];
    let sent = 0;
    await Promise.all((data.items || []).map(async (it) => {
      try {
        await webpush.sendNotification({ endpoint: it.endpoint, keys: { p256dh: it.p256dh, auth: it.auth } },
          JSON.stringify(message(it)), { TTL: it.kind === 'status' ? 3600 : 1800, urgency: 'high' });
        sent++;
      } catch (e) {
        if (e.statusCode === 404 || e.statusCode === 410) gone.push(it.endpoint);
        else { failed.push(`${it.endpoint.slice(8, 20)}:${e.statusCode || 'net'}`); console.error('push failed', e.statusCode, e.body || e.message); }
      }
    }));
    if (gone.length) await rpc('push_gone', { p_secret: secret, p_endpoints: gone });
    res.status(200).json({ sent, gone: gone.length, ...(failed.length ? { failed } : {}) });
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: String(e.message || e) });
  }
};
