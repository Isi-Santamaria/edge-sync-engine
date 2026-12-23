const el = id => document.getElementById(id);
const colours = { POL: '#73c7ff', FIR: '#ffac76', MED: '#79ebbe' };
const names = { POL: 'Police', FIR: 'Fire and Rescue', MED: 'Ambulance' };
const organisation = asset => asset.code.split('-')[1];
const plots = new Map();
const trails = new Map();
let fleet = [];
let snapshotTime;

function plot(group) {
    if (plots.has(group)) return plots.get(group);
    const title = document.createElement('div');
    title.textContent = names[group] ?? group;
    title.style.color = colours[group];
    const count = document.createElement('span');
    title.append(count);
    const canvas = document.createElement('canvas');
    canvas.width = 1000;
    canvas.height = 640;
    const card = document.createElement('article');
    card.append(title, canvas);
    el('areas').append(card);
    el('filter').add(new Option(names[group] ?? group, group));
    const ctx = canvas.getContext('2d');
    ctx.translate(500, 320);
    plots.set(group, { ctx, count });
    return plots.get(group);
}

function draw(group, members) {
    const { ctx, count } = plot(group);
    const colour = colours[group] ?? 'white';
    count.textContent = members.length + ' assets';
    ctx.clearRect(-500, -320, 1000, 640);
    ctx.strokeStyle = '#1c333d';
    ctx.lineWidth = 2;
    ctx.beginPath();
    for (let x = -500; x <= 500; x += 100) {
        ctx.moveTo(x, -320);
        ctx.lineTo(x, 320);
        ctx.moveTo(-500, x);
        ctx.lineTo(500, x);
    }
    ctx.stroke();
    const labels = [];
    for (const asset of members) {
        if (!asset.time) continue;
        const { code, x, heading, battery } = asset;
        const y = -asset.y;
        const track = trails.get(code) ?? [];
        if (track.at(-1)?.time !== asset.time) track.push(asset);
        if (track.length > 180) track.shift();
        trails.set(code, track);
        ctx.strokeStyle = colour + '88';
        ctx.lineWidth = 4;
        ctx.beginPath();
        for (const p of track) ctx.lineTo(p.x, -p.y);
        ctx.stroke();
        ctx.save();
        ctx.translate(x, y);
        ctx.rotate(heading * Math.PI / 180);
        ctx.fillStyle = asset.state === 'Online' ? colour : '#f6bd69';
        ctx.strokeStyle = '#08131a';
        ctx.beginPath();
        if (battery != null) {
            ctx.moveTo(0, -17);
            ctx.lineTo(13, 13);
            ctx.lineTo(-13, 13);
            ctx.closePath();
        } else if (asset.pattern === 'waypoints') ctx.rect(-11, -11, 22, 22);
        else ctx.arc(0, 0, 10, 0, Math.PI * 2);
        ctx.fill();
        ctx.stroke();
        ctx.restore();

        // Stack labels when aircraft and crew are at the same vehicle.
        let labelY = y;
        while (labels.some(p => Math.abs(x - p.x) < 85 && Math.abs(labelY - p.y) < 32))
            labelY += y > 0 ? -36 : 36;
        labels.push({ x, y: labelY });
        ctx.fillStyle = '#ecf8ff';
        ctx.font = 'bold 28px monospace';
        ctx.fillText(code.split('-').at(-1), x + 22, labelY + 9);
    }
}

function renderTable() {
    const filter = el('filter').value;
    const rows = fleet.filter(a => !filter || organisation(a) === filter).map(a => {
        const tr = document.createElement('tr');
        const age = a.time ? ((snapshotTime - Date.parse(a.time)) / 1000).toFixed(1) + ' s' : '—';
        const success = a.generated ? (100 * a.delivered / a.generated).toFixed(1) + '%' : '—';
        const values = a.time ? [a.phase.replaceAll('_', ' '), a.speed.toFixed(1) + ' m/s',
            a.altitude.toFixed(1) + ' m', Math.round(a.heading) % 360 + '°',
            a.battery == null ? '—' : a.battery.toFixed(1) + '%',
            a.lat.toFixed(5) + ', ' + a.lon.toFixed(5)] : Array(6).fill('—');
        for (const value of [a.code, a.connectivity, a.state, age, success, ...values]) {
            tr.insertCell().textContent = value;
        }
        tr.cells[0].append(document.createElement('small'));
        tr.cells[0].lastChild.textContent = a.name;
        tr.cells[2].className = a.state.toLowerCase();
        tr.cells[4].title = a.delivered + ' delivered, ' + a.discarded + ' discarded';
        return tr;
    });
    el('rows').replaceChildren(...rows);
}
el('filter').addEventListener('change', renderTable);

async function refresh() {
    try {
        const response = await fetch('/api/fleet', { signal: AbortSignal.timeout(3000) });
        const data = await response.json();
        if (!data.assets) throw new Error(data.status);
        if (Date.now() - Date.parse(data.at) > 5000) throw new Error('Stale positions');
        fleet = data.assets;
        snapshotTime = Date.parse(data.at);
        el('status').textContent = data.status;
        el('status').className = 'live';
        el('last').textContent = data.at.slice(11, 19);
        el('total').textContent = fleet.length;
        el('flying').textContent = fleet.filter(a => a.altitude > 0).length;
        el('rate').textContent = data.rate;
        el('written').textContent = data.written.toLocaleString();
        el('generated').textContent = data.generated.toLocaleString();
        el('discarded').textContent = data.discarded.toLocaleString();
        for (const group of new Set(fleet.map(organisation)))
            draw(group, fleet.filter(a => organisation(a) === group));
        renderTable();
    } catch (error) {
        el('status').className = '';
        el('status').textContent = error.name === 'Error' ? error.message : 'Disconnected';
        el('rate').textContent = '—';
    } finally {
        setTimeout(refresh, 1000);
    }
}
refresh();
