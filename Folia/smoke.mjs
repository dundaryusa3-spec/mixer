import { chromium } from 'playwright';
import { createServer } from 'node:http';
import { extname, resolve, sep } from 'node:path';
import { existsSync, readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
const root = resolve(process.argv[2]);
const mime = {'.css':'text/css','.js':'text/javascript','.html':'text/html','.woff2':'font/woff2','.wasm':'application/wasm','.json':'application/json','.svg':'image/svg+xml','.png':'image/png'};
const server = createServer((req, res) => {
    const path = decodeURIComponent(new URL(req.url,'http://localhost/').pathname);
    const file = resolve(root, path === '/' ? 'index.html' : path.slice(1));
    if (!file.startsWith(root + sep)) return res.writeHead(403).end();
    try {
        const buffer = readFileSync(file);
        res.writeHead(200, {'Content-Type': mime[extname(file)] || 'application/octet-stream'});
        res.end(buffer);
    } catch { res.writeHead(404).end(); }
});
await new Promise(r => server.listen(0, '127.0.0.1', r));
const url = 'http://127.0.0.1:' + server.address().port;
const exe = process.env.CHROME_BIN || ['/usr/bin/google-chrome', '/usr/bin/chromium'].find(existsSync);
const browser = await chromium.launch({ executablePath:exe, args:['--enable-unsafe-swiftshader','--disable-dev-shm-usage'] });
const errors = [];
try {
    const page = await browser.newPage({viewport:{width:800,height:420}});
    page.on('pageerror', e => errors.push(String(e)));
    page.on('console', msg => { if(msg.type() === 'error') { console.log(msg.text().slice(0,170)); if (/initialization failed|unsafe-eval|uncaught|could not load/i.test(msg.text())) errors.push(msg.text().slice(0,170)); } });
    await page.route('**/*', route => route.request().url().startsWith(url) ? route.continue() : route.abort());
    await page.addInitScript(() => {
        window.messages = [];
        window.webkit = { messageHandlers: { mixer:{postMessage: msg => window.messages.push(msg)} } };
    });
    await page.goto(url);
    await page.waitForFunction(() => window.messages.some(m => m.type === 'ready'), null, {timeout:15000});
    const modes = ['pendolo','cadenza','cappella','claddagh','classic','diorama','nebbia','fume','hanabi','lumiere',
        'machi','metaphor','monet','partita','sonnet','still','tempera','tilt','tune'];
    for (const mode of modes) {
        await page.evaluate(mode => {
            const lines = Array.from({length:10}, (_,i) => ({time:i*3, end:(i+1)*3, text:'Night sky ' + i,
                words:[{start:i*3,end:i*3+1,text:'Night',spaceAfter:true},{start:i*3+1,end:i*3+3,text:'sky '+i,spaceAfter:false}],
                background:[], voice:'lead', extra:'Gece '+i}));
            window.mixerLoad({title:'Test',artist:'Mixer',album:'Folia',duration:30,lines,mode,reduceMotion:false,fontScale:1});
            window.mixerTick({time:7,index:2,paused:false,bass:0.4,mid:0.2,high:0.6});
        }, mode);
        await page.waitForTimeout(530);
        await page.evaluate(() => window.mixerTick({time:9.3,index:3,paused:false,bass:.8,mid:.5,high:.4}));
        await page.waitForTimeout(320);
        const check = await page.evaluate(() => ({
            mode:document.body.dataset.mode,
            error:document.body.dataset.error || window.messages.find(m=>m.type==='error')?.message,
            elements:document.querySelectorAll('#root *').length,
        }));
        console.log(mode, check.elements, check.error ?? '');
        if (check.error || check.mode !== mode || check.elements < 2) errors.push(mode + ' ' + JSON.stringify(check));
        if (process.env.SHOTS) await page.screenshot({path:process.env.SHOTS+'/'+mode+'.png'});
        await page.evaluate(() => window.messages.length=0);
    }
    assert.deepEqual(errors, []);
    console.log('All 19 modes mounted and received both lines.');
} finally {
    await browser.close();
    server.close();
}
