import { useCallback, useEffect, useMemo, useRef, useState, useSyncExternalStore } from 'react';
import { AnimatePresence, MotionConfig, motion } from 'motion/react';
import { PlayerStore, type Transport } from './lib/store';
import { NativeTransport } from './lib/native/transport';
import { tauriEngine } from './lib/native/engine';
import { withWidget } from './lib/native/widget';
import { loadCrossfade } from './lib/native/setting';
import { makeResolver } from './lib/native/open';
import { AccessModel } from './lib/access';
import { accessMode, accessRestart, accessStatus, discordConfig, discordUpdate, emitApp, engineEqualizer, inTauri, listenApp, lyricsAsk, mediaUpdate, miniConfig, miniOpen, setCloseToTray, siteOpen, tauriTransport, updateCheck, updateInstall, updateNotice } from './lib/tauri';
import { UpdateModel, attemptResult, type UpdateProgress } from './lib/update';
import { APP_VERSION } from './lib/version';
import { EqualizerModel, eq, parseSettings } from './lib/equalizer';
import { windowSeen } from './lib/seen';
import { applyMiniCommand, loadMiniSettings, parseMiniCommand, relayBars, relaySnapshots } from './lib/mini';
import { handlePlayerKey } from './lib/keys';
import { MiniOverlay } from './ui/MiniPlayer';
import { webStorage } from './lib/store';
import { loadCloseToTray } from './lib/traysetting';
import { syncMedia } from './lib/media';
import { loadDiscord, syncDiscord } from './lib/discord';
import { mockTransport } from './lib/mock';
import { ApiClient } from './lib/api';
import { idbStore, MemoryStore } from './lib/cache';
import { DataApi } from './lib/data';
import { LibraryModel } from './lib/library';
import { WaveformService } from './lib/waveform';
import { previewCatalog, previewHome, previewLyrics, previewPlaylist, previewPlaylistSite, previewSearch, previewSnapshot, previewWaveform } from './lib/preview';
import { PlaylistModel, type PlaylistRef } from './lib/playlist';
import { PlaylistWriter, playlistSite } from './lib/playlist-writer';
import { PlaylistBook } from './lib/playlist-book';
import { CatalogModel, TrackPool } from './lib/catalog-model';
import { HomeModel } from './lib/home';
import { PlayerBar } from './ui/PlayerBar';
import { QueuePanel } from './ui/QueuePanel';
import { EqualizerSlot } from './ui/EqualizerPanel';
import { UpdateSlot } from './ui/UpdateCard';
import { AddPlayingButton, TrackMenuProvider } from './ui/TrackMenu';
import { NewPlaylistOverlay } from './ui/NewPlaylist';
import { TitleBar } from './ui/TitleBar';
import { LiveBackdrop } from './ui/LiveBackdrop';
import { SiteStyleSync } from './ui/SiteStyleSync';
import { useShortcuts } from './ui/useShortcuts';
import { useCoverTint, useMusicPulse } from './ui/useAmbience';
import { useWaveform } from './ui/useWaveform';
import { Sidebar } from './ui/Sidebar';
import { TopBar } from './ui/TopBar';
import { PAGE_TITLES, useNav } from './ui/nav';
import { Placeholder } from './pages/Placeholder';
import { Settings } from './pages/Settings';
import { LibraryPage } from './pages/Library';
import { HistoryPage } from './pages/History';
import { CatalogPage } from './pages/Catalog';
import { HomePage } from './pages/Home';
import { PlaylistPage } from './pages/Playlist';
import { LyricsClient, LyricsModel } from './lib/lyrics';
import type { Track } from './lib/models';
import { isPlain } from './lib/design';
import { NowScreen } from './now/screen';
import { NowView } from './now/NowView';
import { paperOf } from './now/song';
import { useDesign } from './ui/design';
import { Covered } from './ui/covered';

const NO_PLAYLISTS: never[] = [];
const PREVIEW_NEWS = ['• Эквалайзер: десять ползунков, девять готовых наборов и свои.', '• Большой экран «Сейчас играет»: слова песни едут вместе со звуком.', '• Карточка о новой версии, чтобы не искать её самим.'];

function makeTransport(api: () => ApiClient, holdsEnd: () => boolean): Transport {
  // the app's own player stands in front of the site transport: it plays everything; the site is only the way to its API
  if (inTauri()) return new NativeTransport(tauriTransport(), { crossfade: () => loadCrossfade(webStorage()), engine: withWidget(tauriEngine()), api, stopAtEnd: holdsEnd });
  const q = new URLSearchParams(location.search);
  return mockTransport({ playing: q.get('paused') === null, position: Number(q.get('pos') ?? 42), liked: q.get('liked') !== null });
}

export function App() {
  const app = useMemo(() => {
    let apiRef: ApiClient | null = null;
    let storeRef: PlayerStore | null = null;
    const transport = makeTransport(() => apiRef as ApiClient, () => storeRef?.sleepHoldsEnd() ?? false);
    const real = inTauri();
    const store = new PlayerStore(transport);
    storeRef = store;
    const api = new ApiClient(transport);
    apiRef = api;
    const data = new DataApi(api);
    if (real) store.useResolver(makeResolver(api, data));             // pasted addresses and playlist cards (native/open.ts)
    const disk = real ? idbStore() : new MemoryStore();
    const library = new LibraryModel(data, disk);
    const pool = new TrackPool(data);
    const catalog = new CatalogModel(data, pool, disk);
    const home = new HomeModel(data, pool, disk);
    const playlist = new PlaylistModel(data, pool, real ? undefined : (ref) => previewPlaylist(ref, Date.now(), Number(new URLSearchParams(location.search).get('n')) || ref.trackCount));
    if (!real) {                                                         // a browser preview shows invented data only
      data.search = (query, kind) => previewSearch(query, kind);
      const snap = previewSnapshot(Date.now());
      library.showPreview(snap);
      pool.remember(snap.likedPool);
      catalog.showPreview(previewCatalog(Date.now(), snap));
      home.showPreview(previewHome(snap));
    }
    // The user's own playlists: the menus, the "new playlist" card and the writes; the Library and an open playlist page follow.
    const book = new PlaylistBook({
      writer: new PlaylistWriter(real ? playlistSite(api, async () => (await data.me()).id) : previewPlaylistSite(() => library.getView().snapshot?.ownPlaylists ?? [])),
      say: (text, seconds) => store.showNotice(text, seconds),
      onAdded: (t, id, count) => { library.noteAdded(t, id, count); playlist.noteAdded(t, id); },
      onCreated: (p, first) => library.noteCreated(p, first),
      onUnsure: () => void library.refresh(),
      onOpen: () => void library.loadIfNeeded(),
    });
    const waves = new WaveformService(api);
    // the big screen of the playing track (now/): its words come from LRCLIB, and only after a yes
    const lyrics = new LyricsModel(new LyricsClient(real ? lyricsAsk : previewLyrics()), webStorage());
    const now = new NowScreen(store, lyrics, real ? (t: Track) => waves.all(t.permalinkUrl ?? '', t.waveformUrl) : async (t: Track) => (new URLSearchParams(location.search).has('nowave') ? [] : previewWaveform(t.permalinkUrl?.length ?? 1, 1800)));
    if (!real) (window as { __sqNow?: NowScreen }).__sqNow = now;                 // for the checks in a browser
    const waveformFor = real ? (u: string) => waves.get(u) : async (u: string) => previewWaveform(u.length);
    // Updates (lib/update.ts, updater.rs). A browser preview asks nothing; ?update shows an invented offer, ?update=card its card.
    const updates = new UpdateModel({ current: APP_VERSION, kv: webStorage(), check: updateCheck, install: updateInstall, seen: windowSeen, notice: (v) => { void updateNotice(v).catch(() => undefined); } });
    const offered = real ? null : new URLSearchParams(location.search).get('update');
    if (offered !== null) updates.showPreview({ version: '0.17.0', notes: `Что нового\n${PREVIEW_NEWS.join('\n')}${offered === 'long' ? `\n${PREVIEW_NEWS.join('\n')}` : ''}` }, offered !== '');
    // The equalizer (lib/equalizer.ts, native-engine/src/eq.rs). ?eq opens its panel in a browser preview.
    const equalizer = new EqualizerModel(webStorage(), (g) => { void engineEqualizer(g).catch(() => undefined); });
    // Access to SoundCloud (lib/access.ts, access.rs). ?access=<state> shows an invented state in a browser preview.
    const access = new AccessModel({ status: accessStatus, setMode: accessMode, restart: accessRestart, notice: (t, s) => store.showNotice(t, s), playing: () => store.getClock().playing });
    if (!real) { const q = new URLSearchParams(location.search); access.showPreview(q.get('access'), q.get('mode')); }
    return { store, api, library, catalog, home, playlist, book, waveformFor, transport, updates, equalizer, access, lyrics, now };
  }, []);
  const { store, library, catalog, home, playlist, book, waveformFor, updates, equalizer, access, lyrics, now } = app;
  useEffect(() => () => { app.now.dispose(); app.store.dispose(); app.api.dispose(); if (app.transport instanceof NativeTransport) app.transport.dispose(); }, [app]);
  const view = useSyncExternalStore(store.subscribeView, store.getView);
  useMusicPulse(store, waveformFor);
  const tint = useCoverTint(view.hasTrack ? view.track.artwork : '', store);
  // the waveform of the track that comes next is asked for ahead of time, so its wave has something to draw
  useEffect(() => {
    let url = '';
    const ready = () => { const u = store.getFlow().coming?.url ?? ''; if (u && u !== url) void waveformFor(u).catch(() => undefined); url = u; };
    ready();
    return store.subscribeFlow(ready);
  }, [store, waveformFor]);
  useEffect(() => (inTauri() ? syncMedia(store, (i) => { void mediaUpdate(i).catch(() => undefined); }) : undefined), [store]);
  useEffect(() => {
    if (!inTauri()) return undefined;
    const p = loadDiscord(webStorage());
    void discordConfig(p.enabled, p.clientId).catch(() => undefined);
    return syncDiscord(store, (i) => { void discordUpdate(i).catch(() => undefined); });
  }, [store]);
  useEffect(() => { void setCloseToTray(loadCloseToTray(webStorage())).catch(() => undefined); }, []);
  // Updates: did the last one install? Then the first check after ~10 s and every 6 hours; progress from the Rust side.
  useEffect(() => {
    if (!inTauri()) return undefined;
    const failed = attemptResult(webStorage(), APP_VERSION);
    if (failed) store.showNotice(failed, 12);
    updates.start();
    const off = listenApp('update-progress', (p) => updates.progress(p as UpdateProgress));
    return () => { off(); updates.stop(); };
  }, [store, updates]);
  useEffect(() => {
    if (!inTauri()) return undefined;
    const off = listenApp('access-state', (x) => access.take(x));
    access.start();
    return () => { off(); access.stop(); };
  }, [access]);
  // The tray and the media keys (tray.rs, media.rs): to the own player while it plays, to the site otherwise (lib/keys.ts).
  useEffect(() => listenApp('player-key', (x) => { handlePlayerKey(store, x); }), [store]);

  // The mini player: the card here (over a blurred background) and the small window over other programs (lib/mini.ts).
  const [card, setCard] = useState(() => new URLSearchParams(location.search).has('card'));
  const cardNow = useRef(card);
  cardNow.current = card;
  const closeCard = useCallback(() => setCard(false), []);
  const detach = useCallback(() => { setCard(false); void miniOpen().catch(() => store.showNotice('Не удалось открыть мини-плеер.')); }, [store]);
  useEffect(() => {
    if (!inTauri()) return undefined;
    const m = loadMiniSettings(webStorage());
    void miniConfig(m.onTop, m.hotkey).catch(() => undefined);
    let relay: (() => void) | null = null;
    const offs = [
      listenApp('mini-hello', () => {
        relay?.();
        const a = relaySnapshots(store, (snap) => { void emitApp('mini', 'mini-state', snap).catch(() => undefined); });
        const b = relayBars(store, waveformFor, (x) => { void emitApp('mini', 'mini-bars', x).catch(() => undefined); });
        relay = () => { a(); b(); };
      }),
      listenApp('mini-closed', () => { relay?.(); relay = null; }),
      listenApp('mini-command', (x) => { const c = parseMiniCommand(x); if (c) applyMiniCommand(store, c); }),
      listenApp('mini-back', () => setCard(true)),
    ];
    return () => { offs.forEach((f) => f()); relay?.(); };
  }, [store, waveformFor]);
  const cardBars = useWaveform(waveformFor, card && view.hasTrack ? view.track.url : null);

  // The Catalog's "from your taste" rows follow the Library's genre fingerprint (previews keep their invented rows).
  const lib = useSyncExternalStore(library.subscribe, library.getView);
  const snap = lib.snapshot;
  useEffect(() => { book.follow(snap?.ownPlaylists ?? NO_PLAYLISTS, lib.state.kind === 'failed' ? 'failed' : snap && lib.state.kind === 'ready' ? 'ready' : 'loading'); }, [book, snap, lib.state.kind]);
  useEffect(() => {
    if (!inTauri() || !snap || lib.state.kind !== 'ready') return;
    void catalog.setFingerprint(snap.fingerprint, snap.profile.id);
  }, [catalog, snap, lib.state.kind]);

  // The Home page is built from what the Library and the Catalog loaded; it rebuilds when those change.
  const cat = useSyncExternalStore(catalog.subscribe, catalog.getView);
  const homeInput = (force: boolean) => ({
    sections: cat.sections, charts: cat.charts, fingerprint: snap?.fingerprint ?? null, topArtists: snap?.topArtists ?? [], userId: snap?.profile.id ?? null, force,
  });
  useEffect(() => {
    if (!inTauri() || !snap || lib.state.kind !== 'ready' || cat.state.kind !== 'ready') return;
    void home.update(homeInput(false));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [home, snap, lib.state.kind, cat.sections, cat.charts, cat.state.kind]);
  const q = new URLSearchParams(location.search);
  const startList: PlaylistRef | undefined = !inTauri() && q.get('n') ? {
    id: 'preview', isSystem: false, title: 'Ночная дорога', subtitle: 'Example Artist', artworkUrl: null, permalinkUrl: 'https://soundcloud.com/example/sets/night-road', trackCount: Number(q.get('n')), likes: 1840, isAlbum: false, genre: null,
  } : undefined;
  const nav = useNav((q.get('page') as never) || 'home', startList);
  const searchBox = useRef<HTMLInputElement>(null);
  const [incoming, setIncoming] = useState<{ q: string; tick: number } | null>(null);

  // Each screen remembers how far it was scrolled, so "back" returns to the same place.
  const main = useRef<HTMLElement>(null);
  const scrolls = useRef(new Map<number, number>());
  const remember = () => { if (main.current) scrolls.current.set(nav.at, main.current.scrollTop); };
  const restore = (at: number) => { if (main.current) main.current.scrollTop = scrolls.current.get(at) ?? 0; };
  const walk = (fn: () => void) => () => { remember(); fn(); };
  const goTo = (p: Parameters<typeof nav.go>[0]) => { remember(); for (const k of [...scrolls.current.keys()]) if (k > nav.at) scrolls.current.delete(k); nav.go(p); };
  const focusSearch = () => { searchBox.current?.focus(); searchBox.current?.select(); };
  const search = (text: string) => { setIncoming((i) => ({ q: text, tick: (i?.tick ?? 0) + 1 })); goTo('catalog'); };
  const reload = () => {
    if (nav.page === 'library' || nav.page === 'history') void library.refresh();
    else if (nav.page === 'catalog') void catalog.refresh();
    else if (nav.page === 'home') void home.update(homeInput(true));
  };
  // a browser preview opens the queue screen at once with ?queue (to look at it)
  useEffect(() => {
    if (inTauri() || !new URLSearchParams(location.search).has('queue')) return undefined;
    const id = setTimeout(() => { if (!store.getView().queueOpen) store.toggleQueue(); }, 400);
    return () => clearTimeout(id);
  }, [store]);
  useEffect(() => equalizer.setBeyond(view.track.asIs === true), [equalizer, view.track.asIs]);
  // The equalizer and the queue stand in the same place, one at a time.
  useEffect(() => {
    const offs = [
      equalizer.subscribe(() => { if (equalizer.getView().open && store.getView().queueOpen) store.closeQueue(); }),
      store.subscribeView(() => { if (store.getView().queueOpen) equalizer.close(); }),
    ];
    return () => offs.forEach((f) => f());
  }, [equalizer, store]);
  useEffect(() => {
    if (inTauri() || !new URLSearchParams(location.search).has('eq')) return undefined;
    const want = new URLSearchParams(location.search).get('eq')!;
    if (want) equalizer.change(want.startsWith('{') ? () => parseSettings(want) : eq.choose(want));
    const id = setTimeout(equalizer.show, 400);
    return () => clearTimeout(id);
  }, [equalizer]);
  // The big screen: only the plain looks have it. Going to another page closes it.
  const { preset, tokens } = useDesign();
  const paper = useMemo(() => (isPlain(preset) ? paperOf(preset, tokens) : null), [preset, tokens]);
  useEffect(() => { now.setPaper(paper); }, [now, paper]);
  useEffect(() => { now.blocked = () => cardNow.current || !!book.getView().draft || !!document.querySelector('[role="menu"]'); now.over = () => equalizer.getView().open; }, [now, book, equalizer]);
  const covered = useSyncExternalStore(now.subscribe, () => now.getState().covered);
  const leave = (fn: () => void) => () => { now.close(); fn(); };
  useShortcuts({
    store, focusSearch: () => { if (now.isShown) { now.close(); setTimeout(focusSearch, 60); } else focusSearch(); }, goTo: (p) => leave(() => goTo(p))(), back: leave(walk(nav.back)), forward: leave(walk(nav.forward)),
    mini: () => setCard((c) => !c), big: () => { if (!now.isShown) setCard(false); now.toggle(); },
    equalizer: () => { setCard(false); equalizer.toggle(); },
  });
  // the notification about a new version was clicked: the window is back (notice.rs), and the card is in sight
  useEffect(() => listenApp('update-notice', () => { now.close(); setCard(false); updates.showCard(); }), [now, updates]);
  // a browser preview opens it at once with ?now
  useEffect(() => {
    if (inTauri() || !new URLSearchParams(location.search).has('now')) return undefined;
    const id = setTimeout(() => now.open(), 500);
    return () => clearTimeout(id);
  }, [now]);
  const openList = (r: PlaylistRef) => { remember(); for (const k of [...scrolls.current.keys()]) if (k > nav.at) scrolls.current.delete(k); nav.openPlaylist(r); };

  return (
    <MotionConfig reducedMotion="user">
      <TrackMenuProvider store={store} book={book}>
      <div className="flex h-full flex-col">
        {(inTauri() || q.has('titlebar')) && <TitleBar />}
        <SiteStyleSync />
        <div className="relative flex min-h-0 flex-1">
          <Covered value={covered}>
          <div className="contents" inert={covered} style={covered ? { visibility: 'hidden' } : undefined}>
          <Sidebar page={nav.page} onGo={goTo} onSearch={focusSearch} />
          <div className="relative isolate flex min-w-0 flex-1 flex-col bg-gradient-to-b from-content-top to-content-bottom">
            <LiveBackdrop tint={tint} />
            <TopBar
              store={store} canBack={nav.canBack} canForward={nav.canForward} onBack={walk(nav.back)} onForward={walk(nav.forward)}
              onReload={reload} onSearch={search} onUpload={() => void siteOpen('/upload')} inputRef={searchBox} updates={updates}
            />
            <main ref={main} className="relative z-[1] min-h-0 flex-1 overflow-y-auto" style={{ paddingBottom: view.hasTrack ? 144 : 0 }}>
              <AnimatePresence mode="wait" initial={false}>
                <motion.div key={`${nav.at}:${nav.page}:${nav.playlist?.id ?? ''}`} initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0 }} transition={{ duration: 0.16 }} onAnimationStart={() => restore(nav.at)}>
                  {nav.playlist ? <PlaylistPage model={playlist} playlist={nav.playlist} player={store} view={view} onBack={walk(nav.back)} from={PAGE_TITLES[nav.page]} />
                    : nav.page === 'settings' ? <Settings store={store} library={library} updates={updates} equalizer={equalizer} access={access} lyrics={lyrics} onClose={nav.canBack ? walk(nav.back) : () => goTo('home')} />
                    : nav.page === 'library' ? <LibraryPage model={library} player={store} view={view} onOpenPlaylist={openList} />
                    : nav.page === 'home' ? <HomePage home={home} library={library} catalog={catalog} player={store} view={view} waveformFor={waveformFor} onRefresh={() => void home.update(homeInput(true))} onOpenPlaylist={openList} />
                    : nav.page === 'catalog' ? <CatalogPage model={catalog} player={store} view={view} onOpenPlaylist={openList} incoming={incoming} />
                    : nav.page === 'history' ? <HistoryPage model={library} player={store} view={view} />
                    : <Placeholder page={nav.page} />}
                </motion.div>
              </AnimatePresence>
            </main>
            <UpdateSlot updates={updates} isPlaying={() => store.getClock().playing} bar={view.hasTrack} hidden={covered} />
            <QueuePanel store={store} />
            {!covered && <EqualizerSlot model={equalizer} bar={view.hasTrack} />}
            <PlayerBar store={store} waveformFor={waveformFor} now={now} equalizer={equalizer} onMini={() => setCard(true)} />
          </div>
          </div>
          </Covered>
          {paper && <NowView now={now} store={store} paper={paper} under={card} />}
          {covered && <EqualizerSlot model={equalizer} bar={false} over />}
          <MiniOverlay s={store} bars={cardBars} plus={<AddPlayingButton s={store} icon={19} />} open={card} onClose={closeCard} onDetach={detach} />
          <NewPlaylistOverlay book={book} />
        </div>
      </div>
      </TrackMenuProvider>
    </MotionConfig>
  );
}
