/* Panta cloud: shared by the farmer app and the buyer app.
   Needs config.js (your Supabase address and public key) and supabase-js loaded first. */
window.PC = (() => {
  const c = window.PANTA_CONFIG || {};
  const live = !!(c.supabaseUrl && c.supabaseAnonKey && window.supabase);
  const sb = live ? window.supabase.createClient(c.supabaseUrl, c.supabaseAnonKey, { auth: { persistSession: true, autoRefreshToken: true } }) : null;
  const esc = v => String(v ?? '').replace(/[&<>"']/g, ch => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch]));
  /* Farmers sign in with mobile number + 6-digit PIN. Behind the scenes that is an email-style login, so no SMS fees. */
  const phoneEmail = ph => `${String(ph).replace(/\D/g, '').slice(-10)}@${c.farmerEmailDomain || 'farmer.panta.in'}`;
  async function user() { if (!sb) return null; const { data } = await sb.auth.getSession(); return data.session?.user || null; }
  async function profile() { const u = await user(); if (!u) return null; const { data } = await sb.from('profiles').select('*').eq('id', u.id).maybeSingle(); return data; }
  async function signUp({ email, password, role, name = '', village = '', district = '', business = '', phone = '' }) {
    const { data, error } = await sb.auth.signUp({ email, password });
    if (error) throw error;
    if (!data.session) { const r = await sb.auth.signInWithPassword({ email, password }); if (r.error) throw new Error('Account made, but sign-in needs email confirmation. In Supabase, turn off "Confirm email".'); }
    const id = (await user()).id;
    let e = (await sb.from('profiles').upsert({ id, role, name, village, district, business })).error; if (e) throw e;
    e = (await sb.from('contacts').upsert({ id, phone })).error; if (e) throw e;
    return id;
  }
  async function signIn(email, password) { const { error } = await sb.auth.signInWithPassword({ email, password }); if (error) throw error; }
  async function signOut() { await sb.auth.signOut(); }
  async function ai(req) {
    const { data, error } = await sb.functions.invoke('ai', { body: req });
    if (error) { let m = error.message; try { const j = await error.context?.json?.(); m = j?.error || m; } catch (_) {} throw { code: error.context?.status === 429 ? 'rate_limited' : 'error', message: m }; }
    if (data?.error) throw { code: 'error', message: data.error };
    return data;
  }
  async function shrink(file, max = 1280) {
    const bmp = await createImageBitmap(file); const s = Math.min(1, max / Math.max(bmp.width, bmp.height));
    const cv = document.createElement('canvas'); cv.width = Math.round(bmp.width * s); cv.height = Math.round(bmp.height * s);
    cv.getContext('2d').drawImage(bmp, 0, 0, cv.width, cv.height); return new Promise(r => cv.toBlob(r, 'image/jpeg', 0.82));
  }
  async function upload(file, folder = 'p') {
    const u = await user(); if (!u) throw new Error('Not signed in');
    const blob = await shrink(file); const path = `${u.id}/${folder}-${Date.now()}-${Math.random().toString(36).slice(2, 7)}.jpg`;
    const { error } = await sb.storage.from('photos').upload(path, blob, { contentType: 'image/jpeg' }); if (error) throw error;
    return sb.storage.from('photos').getPublicUrl(path).data.publicUrl;
  }
  const fmtD = d => d ? new Date(d).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' }) : '-';
  const safeUrl = u => /^https:\/\//.test(String(u || '')) ? esc(u) : '';
  /* Crop passport: built by the database from the farm diary, sensor and valve records */
  function passportHtml(p) {
    if (!p) return '<p>No passport data.</p>';
    const s = p.sensor || {}, ir = p.irrigation || {}, f = p.farmer || {};
    const badge = p.sprays.length === 0 ? ['ok', 'No sprays recorded this season'] : p.all_sprays_safe ? ['ok', 'Every spray respected its waiting period before harvest'] : ['bad', 'A spray was inside its waiting period at harvest'];
    const tl = [];
    if (p.sow_date) tl.push([p.sow_date, 'Sown', p.crop, '']);
    p.fertilizer.forEach(x => tl.push([x.date, 'Fertilizer', `${x.item} ${x.qty ?? ''} ${x.unit || ''}`, '']));
    p.sprays.forEach(x => tl.push([x.date, 'Spray', `${x.item} ${x.qty ?? ''} ${x.unit || ''} · waiting ${x.phi_days} d · sprayed ${x.days_before_harvest} d before harvest${x.photo ? ' · bottle photo' : ''}`, x.safe ? 'ok' : 'bad']));
    tl.push([p.harvest_date, 'Harvest', '', '']);
    tl.sort((a, b) => String(a[0]).localeCompare(String(b[0])));
    return `<div class="pp">
      <div class="ppb ${badge[0]}">${badge[0] === 'ok' ? '✓' : '!'} ${esc(badge[1])}</div>
      <div class="ppg">
        <div><b>${esc(s.days ?? 0)}</b><span>days of sensor data</span></div>
        <div><b>${esc(s.device_readings ?? 0)}</b><span>readings from the field device</span></div>
        <div><b>${s.avg_moisture != null ? esc(s.avg_moisture) + '%' : '-'}</b><span>average soil moisture</span></div>
        <div><b>${esc(ir.times ?? 0)}</b><span>waterings (${esc(ir.auto ?? 0)} automatic)</span></div>
        <div><b>${esc(p.fertilizer.length)}</b><span>fertilizer doses logged</span></div>
        <div><b>${esc(p.sprays.length)}</b><span>sprays logged</span></div>
      </div>
      ${s.avg_n != null ? `<p class="pps">Soil averages: N ${esc(s.avg_n)} · P ${esc(s.avg_p)} · K ${esc(s.avg_k)} mg/kg · pH ${esc(s.avg_ph)}</p>` : ''}
      <ol class="ppt">${tl.map(r => `<li class="${r[3]}"><span>${esc(fmtD(r[0]))}</span><b>${esc(r[1])}</b> ${esc(r[2])}</li>`).join('')}</ol>
      <p class="pps">Farmer: <b>${esc(f.name)}</b>, ${esc(f.village)} ${esc(f.district)} · ${f.rating ? '★ ' + esc(f.rating) + ` (${esc(f.ratings)})` : 'no ratings yet'} · ${esc(f.deals)} completed deals · member since ${esc(fmtD(f.member_since))}</p>
      <p class="pps">Built by Panta from the farmer's sensor box, valve records and spray diary. Sensor readings marked "from the field device" cannot be typed in by the farmer.</p>
    </div>`;
  }
  const passportCss = `.pp{display:flex;flex-direction:column;gap:10px}.ppb{padding:10px 12px;border-radius:12px;font-weight:700}.ppb.ok{background:var(--gs);color:var(--g)}.ppb.bad{background:var(--rs);color:var(--r)}
.ppg{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,130px),1fr));gap:8px}.ppg div{background:var(--bg);border:1px solid var(--line);border-radius:12px;padding:10px;display:flex;flex-direction:column}.ppg b{font-size:1.3rem}.ppg span{font-size:.82rem;color:var(--mute)}
.pps{font-size:.88rem;color:var(--mute)}.ppt{list-style:none;margin:0;padding:0;border-left:3px solid var(--line)}.ppt li{padding:6px 0 6px 12px;position:relative;font-size:.92rem}.ppt li::before{content:"";position:absolute;left:-7px;top:12px;width:11px;height:11px;border-radius:6px;background:var(--line)}.ppt li.ok::before{background:var(--g)}.ppt li.bad::before{background:var(--r)}.ppt li span{display:inline-block;min-width:96px;color:var(--mute);font-size:.85rem}`;
  return { live, sb, esc, phoneEmail, user, profile, signUp, signIn, signOut, ai, shrink, upload, passportHtml, passportCss, fmtD, safeUrl };
})();
