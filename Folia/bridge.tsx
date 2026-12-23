// Mixer host for Folia's bundled visualizers. Playback and seeking stay in the native player.
import React from 'react';
import { createRoot } from 'react-dom/client';
import { motionValue } from 'framer-motion';
import { Buffer } from 'buffer';
// Pixi's CSP polyfill generates uniform setters without dynamic JavaScript.
import 'pixi.js/unsafe-eval';
import './src/i18n/config';
import './src/index.css';
import VisualizerRenderer from './src/components/visualizer/VisualizerRenderer';
import { getVisualizerRegistryEntry } from './src/components/visualizer/registry';
import { DEFAULT_PENDOLO_TUNING, type AudioBands, type Line, type Theme, type Word } from './src/types';
import { DEFAULT_VISUALIZER_BACKGROUND_MODE, isBuiltinVisualizerMode } from './src/types/visualizerModes';
import { backgroundTuningConfig, collectVisualizerTunings, getStoredVisualizerTunings } from './src/components/visualizer/tuningRegistry';
import { useMotionSettingsStore } from './src/stores/useMotionSettingsStore';
import { annotateLyricLines } from './src/utils/lyrics/renderHints';

type NativeWord = { text: string; start: number; end: number; spaceAfter: boolean };
type NativeLine = {
    text: string;
    time: number;
    end?: number;
    words?: NativeWord[];
    background?: NativeWord[];
    extra?: string;
    voice?: 'lead' | 'duet' | 'together';
};
type Track = {
    title: string;
    artist: string;
    album: string;
    duration: number;
    cover?: string | null;
    lines: NativeLine[];
    mode: string;
    reduceMotion: boolean;
    fontScale: number;
};
type Tick = { time: number; index: number; paused: boolean; bass: number; mid: number; high: number };
type Message = { type: 'ready' } | { type: 'seek'; time: number } | { type: 'error'; message: string };

declare global {
    interface Window {
        mixerLoad: (track: Track) => void;
        mixerTick: (clock: Tick) => void;
    }
}

Object.assign(globalThis, { Buffer });
const post = (message: Message) => {
    const host = window as Window & { webkit?: { messageHandlers?: { mixer?: { postMessage(m: Message): void } } } };
    host.webkit?.messageHandlers?.mixer?.postMessage(message);
};
function fail(error: unknown) {
    const message = error instanceof Error ? error.message : String(error);
    document.body.dataset.error = message;
    post({ type: 'error', message });
}
window.addEventListener('error', e => fail(e.error ?? e.message));
window.addEventListener('unhandledrejection', e => fail(e.reason));
class Boundary extends React.Component<React.PropsWithChildren, { failed: boolean }> {
    state = { failed: false };
    static getDerivedStateFromError() { return { failed: true }; }
    componentDidCatch(error: Error) { fail(error); }
    render() { return this.state.failed ? null : this.props.children; }
}

const number = (n: number | undefined, fallback = 0) => typeof n === 'number' && Number.isFinite(n) ? n : fallback;
const level = (n: number) => Math.max(0, Math.min(1, number(n)));
function words(input: NativeWord[] = []): Word[] {
    return input.map((w, i) => ({
        text: w.text + (w.spaceAfter && i + 1 < input.length && !/\s$/.test(w.text) ? ' ' : ''),
        startTime: number(w.start),
        endTime: Math.max(number(w.start) + 0.001, number(w.end)),
    }));
}
function lyrics(track: Track): Line[] {
    // Keep blank and simultaneous rows: Swift's index refers to the original array.
    return annotateLyricLines(track.lines.map((row, i): Line => {
        const startTime = number(row.time);
        const timed = words(row.words);
        const backing = words(row.background);
        const next = track.lines[i + 1]?.time;
        const tail = timed.at(-1)?.endTime ?? (next > startTime ? next : track.duration > startTime ? track.duration : startTime + 4);
        const endTime = Math.max(startTime + 0.001, row.end != null && row.end > startTime ? row.end : tail);
        return {
            id: String(i),
            agentId: row.voice ?? 'lead',
            startTime, endTime,
            fullText: row.text,
            words: timed.length || !row.text ? timed : [{ text: row.text, startTime, endTime }],
            translation: row.extra || undefined,
            backgroundVocal: backing.length ? {
                text: backing.map(w => w.text).join(''),
                startTime: backing[0].startTime,
                endTime: backing[backing.length - 1].endTime,
                words: backing,
                agentId: 'backing',
            } : undefined,
        };
    }));
}

const theme: Theme = {
    name: 'Mixer', backgroundColor: '#091222', primaryColor: '#F6FAFF',
    accentColor: '#91E5E6', secondaryColor: '#ABC4D9', fontStyle: 'sans',
    animationIntensity: 'normal',
};
const defaults = Object.fromEntries(getStoredVisualizerTunings().map(t => [t.settingsKey, t.defaults]));
const visualizerTunings = collectVisualizerTunings(defaults);
visualizerTunings.pendolo = { ...DEFAULT_PENDOLO_TUNING, showCoverOnWatchFace: true, showGearDecor: 'full' };
const background = { mode: DEFAULT_VISUALIZER_BACKGROUND_MODE, ...backgroundTuningConfig(defaults) };
const glass: Theme = { ...theme, fontWeight: 300, backgroundColor: '#010104', primaryColor: '#d4eff0',
    secondaryColor: '#758798', accentColor: '#9baed6' };
const sky = Array.from({length: 94}, (_, i) => {
    const x = (0.5 + Math.sin(i * 178.32 + 3.14) * 0.49) * 100;
    const y = ((i * 0.618033989 + 0.138) % 1) * 100;
    const bright = i % 7 === 0;
    return 'radial-gradient(circle at ' + x + '% ' + y + '%, rgba(190,228,246,' +
        (bright ? 0.84 : 0.38) + '), transparent ' + (bright ? 1.75 : 0.86) + 'px)';
}).join(',');
const currentTime = motionValue(0);
const audioPower = motionValue(0);
const audioBands: AudioBands = {
    bass: motionValue(0), lowMid: motionValue(0), mid: motionValue(0),
    vocal: motionValue(0), treble: motionValue(0),
};

const root = createRoot(document.getElementById('root')!);
let track: Track | undefined;
let lines: Line[] = [];
let clock: Tick = { time: 0, index: -1, paused: true, bass: 0, mid: 0, high: 0 };
let anchor = 0;
let last = 0;
let frame = 0;
let revision = 0;

function seek(time: number) {
    if (Number.isFinite(time)) post({ type: 'seek', time: Math.max(0, time) });
}
function paint() {
    if (!track) return;
    const { title, artist, album, duration, cover, mode, reduceMotion, fontScale } = track;
    const scale = Math.min(3, Math.max(0.5, number(fontScale, 1)));
    const seed = JSON.stringify([title, artist, album, duration]);
    const entry = getVisualizerRegistryEntry(mode);
    const dial = mode === 'pendolo';
    const wide = window.innerWidth > window.innerHeight * 1.12;
    const palette = dial ? glass : theme;
    const tunes = dial ? { ...visualizerTunings, pendolo: {
        ...DEFAULT_PENDOLO_TUNING, ...visualizerTunings.pendolo, wheelCenterX: wide ? 0.211 : 0.067,
        arcRadius: wide ? Math.min(0.55, 0.317 * window.innerWidth / window.innerHeight - 0.06) : 0.31,
        activeScale: 1.26, parallaxDepth: 0, showGearDecor: 'full' as const,
    } } : visualizerTunings;
    const font = dial ? scale * Math.max(0.54, Math.min(1.65, window.innerWidth / 855)) : scale;
    root.render(
        <Boundary key={revision}>
            <div style={{ position: 'absolute', inset: 0, overflow: 'hidden', backgroundColor: palette.backgroundColor, color: palette.primaryColor,
                        backgroundImage: dial ? sky + ',radial-gradient(circle at 16% 50%, #2e394e 0%, #171c27 27%, #000 56%)' : undefined }}
                onClick={entry.seeksOnLineClick ? undefined : event => {
                    if (event.defaultPrevented || clock.index < 0) return;
                    const selected = lines[clock.index];
                    if (selected && selected.fullText && (event.target as Element).closest('button, a, input') === null) {
                        seek(selected.startTime);
                    }
                }}>
                <VisualizerRenderer
                    mode={mode} visualizerTunings={tunes} background={dial ? {transparent: true, mode: 'common'} : background}
                    currentTime={currentTime} currentLineIndex={clock.index}
                    duration={duration} lines={lines} paused={clock.paused}
                    audioPower={audioPower} audioBands={audioBands}
                    seed={seed} songTitle={title} songArtist={artist} songAlbum={album}
                    coverUrl={cover || null} theme={palette} subtitleTheme={palette} isDaylight={false}
                    staticMode={reduceMotion} backgroundStaticMode={reduceMotion}
                    lyricsFontScale={font} subtitleFontScale={font}
                    showText showHarmonySubtitle showSubtitleTranslation isPlayerChromeHidden
                    onLyricLineSeek={seek}
                />
            </div>
        </Boundary>,
    );
}

function animate(now: number) {
    frame = 0;
    if (clock.paused || !track || document.hidden) return;
    // Never run far ahead of the native decoder if the network stalls or WebKit resumes.
    const age = Math.max(0, (now - anchor) / 1000);
    const t = clock.time + Math.min(0.25, age);
    currentTime.set(track.duration > 0 ? Math.min(t, track.duration) : t);
    const k = 1 - Math.exp(-Math.max(0, now - last) / 45);
    last = now;
    const mix = (value: number, target: number) => value + ((age > 0.25 ? 0 : level(target)) - value) * k;
    const bass = mix(audioBands.bass.get(), clock.bass);
    const mid = mix(audioBands.mid.get(), clock.mid);
    const high = mix(audioBands.treble.get(), clock.high);
    audioBands.bass.set(bass);
    audioBands.lowMid.set((bass + mid) / 2);
    audioBands.mid.set(mid);
    audioBands.vocal.set(0.7 * mid + 0.3 * high);
    audioBands.treble.set(high);
    audioPower.set(Math.sqrt((bass * bass + mid * mid + high * high) / 3));
    if (age < 0.65) frame = requestAnimationFrame(animate);
}

window.mixerTick = tick => {
    if (!track) return;
    const index = Number.isInteger(tick.index) && tick.index >= 0 && tick.index < lines.length ? tick.index : -1;
    const changed = clock.index !== index || clock.paused !== tick.paused;
    clock = { ...tick, index, time: number(tick.time) };
    anchor = performance.now();
    if (clock.paused) {
        cancelAnimationFrame(frame);
        frame = 0;
        currentTime.set(clock.time);
        audioPower.set(0);
        for (const band of [audioBands.bass, audioBands.lowMid, audioBands.mid, audioBands.vocal, audioBands.treble]) band.set(0);
    } else if (!frame && !document.hidden) {
        currentTime.set(clock.time);
        last = anchor;
        frame = requestAnimationFrame(animate);
    }
    if (changed) paint();
};
window.mixerLoad = next => {
    try {
        if (!isBuiltinVisualizerMode(next.mode)) throw new Error('Unsupported Folia mode: ' + next.mode);
        const nextLines = lyrics(next);
        track = next;
        lines = nextLines;
        revision++;
        delete document.body.dataset.error;
        document.body.dataset.mode = next.mode;
        useMotionSettingsStore.setState({ followSystemReducedMotion: true, systemPrefersReducedMotion: !!next.reduceMotion });
        window.mixerTick({ time: 0, index: -1, paused: true, bass: 0, mid: 0, high: 0 });
        paint();
    } catch (error) {
        fail(error);
    }
};
document.addEventListener('visibilitychange', () => {
    if (document.hidden) {
        cancelAnimationFrame(frame);
        frame = 0;
    } else if (!clock.paused && !frame) {
        frame = requestAnimationFrame(animate);
    }
});
window.addEventListener('resize', () => { if (track?.mode === 'pendolo') paint(); });
post({ type: 'ready' });
