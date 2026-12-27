import type { ReactNode } from 'react';

const base = { width: 20, height: 20, viewBox: '0 0 24 24', fill: 'none', stroke: 'currentColor', strokeWidth: 1.8, strokeLinecap: 'round', strokeLinejoin: 'round' } as const;
const mk = (d: ReactNode) => (p: { size?: number; className?: string; fill?: boolean }) => (
  <svg {...base} width={p.size ?? 20} height={p.size ?? 20} className={p.className} fill={p.fill ? 'currentColor' : 'none'} aria-hidden>{d}</svg>
);

export const Home = mk(<path d="M4 11l8-7 8 7v8a1 1 0 0 1-1 1h-4v-6H9v6H5a1 1 0 0 1-1-1z" />);
export const Compass = mk(<><circle cx="12" cy="12" r="9" /><path d="M15.5 8.5l-2 5-5 2 2-5z" /></>);
export const Library = mk(<path d="M5 4v16M10 4v16M15 5l4 .8-2.6 14.4L12.4 19.4z" />);
export const History = mk(<><path d="M4 12a8 8 0 1 0 2.4-5.7L4 8.5" /><path d="M4 4v4.5h4.5M12 8v4l3 2" /></>);
export const Gear = mk(<><circle cx="12" cy="12" r="3" /><path d="M19 12a7 7 0 0 0-.1-1.2l2-1.5-2-3.4-2.3.9a7 7 0 0 0-2.1-1.2L14 3h-4l-.5 2.6a7 7 0 0 0-2.1 1.2l-2.3-.9-2 3.4 2 1.5a7 7 0 0 0 0 2.4l-2 1.5 2 3.4 2.3-.9a7 7 0 0 0 2.1 1.2L10 21h4l.5-2.6a7 7 0 0 0 2.1-1.2l2.3.9 2-3.4-2-1.5c.1-.4.1-.8.1-1.2z" /></>);
export const Back = mk(<path d="M15 5l-7 7 7 7" />);
export const Forward = mk(<path d="M9 5l7 7-7 7" />);
export const Globe = mk(<><circle cx="12" cy="12" r="9" /><path d="M3 12h18M12 3c3 3 3 15 0 18M12 3c-3 3-3 15 0 18" /></>);
export const Play = mk(<path d="M8 5l11 7-11 7z" />);
export const Pause = mk(<><path d="M8 5v14M16 5v14" strokeWidth={3} /></>);
export const Next = mk(<><path d="M6 5l9 7-9 7zM18 5v14" /></>);
export const Prev = mk(<><path d="M18 5l-9 7 9 7zM6 5v14" /></>);
export const Heart = mk(<path d="M12 20s-7-4.4-7-10a4 4 0 0 1 7-2.6A4 4 0 0 1 19 10c0 5.600-7 10-7 10z" />);
export const Shuffle = mk(<path d="M3 7h3.5a4 4 0 0 1 3.200 1.600l4.600 6.800A4 4 0 0 0 17.500 17H21m0 0l-3-3m3 3l-3 3M3 17h3.500A4 4 0 0 0 9.600 15.500M14.300 8.600A4 4 0 0 1 17.500 7H21m0 0l-3-3m3 3l-3 3" />);
export const Volume = mk(<><path d="M4 9.500v5h3.500L12 18.500v-13L7.500 9.500z" /><path d="M15.500 9a4 4 0 0 1 0 6M18 6.500a8 8 0 0 1 0 11" /></>);
export const VolumeOff = mk(<><path d="M4 9.500v5h3.500L12 18.500v-13L7.500 9.500z" /><path d="M16 9.500l5 5M21 9.500l-5 5" /></>);
export const Down = mk(<path d="M5 9l7 7 7-7" />);
export const Up = mk(<path d="M5 15l7-7 7 7" />);
export const Words = mk(<path d="M5 4.5h14a1.500 1.500 0 0 1 1.500 1.500v9a1.500 1.500 0 0 1-1.500 1.500h-7L7.500 20v-3.500H5A1.500 1.500 0 0 1 3.500 15V6A1.500 1.500 0 0 1 5 4.500zM8 9h8M8 12.500h5" />);
export const Note = mk(<path d="M9 18V6l10-2v12M9 18a3 3 0 1 1-3-3 3 3 0 0 1 3 3zm10-2a3 3 0 1 1-3-3 3 3 0 0 1 3 3z" />);
export const Refresh = mk(<><path d="M20 12a8 8 0 1 1-2.4-5.7L20 8.5" /><path d="M20 4v4.500h-4.500" /></>);
export const External = mk(<path d="M14 4h6v6M20 4l-9 9M18 14v5a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1h5" />);
export const Search = mk(<><circle cx="11" cy="11" r="7" /><path d="m20 20-3.5-3.5" /></>);
export const User = mk(<><circle cx="12" cy="8" r="4" /><path d="M4 21a8 8 0 0 1 16 0" /></>);
export const Upload = mk(<><path d="M12 16V4M7 9l5-5 5 5" /><path d="M5 20h14" /></>);
export const Download = mk(<><path d="M12 4v12M7 11l5 5 5-5" /><path d="M5 20h14" /></>);
export const Moon = mk(<path d="M20 14.5A8 8 0 0 1 9.5 4a8 8 0 1 0 10.5 10.5z" />);
export const Mini = mk(<><rect x="3" y="5" width="18" height="14" rx="2" /><rect x="11.5" y="11.5" width="7" height="5" rx="1" fill="currentColor" stroke="none" /></>);
export const Close = mk(<path d="M6 6l12 12M18 6L6 18" />);
export const Expand = mk(<path d="M14 4h6v6M10 20H4v-6M20 4l-7 7M4 20l7-7" />);
export const Repeat = mk(<path d="M17 3l3 3-3 3M4 11V9.5A3.5 3.5 0 0 1 7.5 6H20M7 21l-3-3 3-3M20 13v1.5a3.5 3.5 0 0 1-3.5 3.5H4" />);
export const RepeatOne = mk(<><path d="M17 3l3 3-3 3M4 11V9.5A3.5 3.5 0 0 1 7.5 6H20M7 21l-3-3 3-3M20 13v1.5a3.5 3.5 0 0 1-3.5 3.5H4" /><path d="M11 10.5l1.5-1v5" strokeWidth={1.6} /></>);
export const QueueList = mk(<><path d="M4 6h16M4 11h16M4 16h9" /><path d="M16 14.5l5 3-5 3z" fill="currentColor" /></>);
export const Grip = mk(<><circle cx="9" cy="6" r="1.2" fill="currentColor" /><circle cx="15" cy="6" r="1.2" fill="currentColor" /><circle cx="9" cy="12" r="1.2" fill="currentColor" /><circle cx="15" cy="12" r="1.2" fill="currentColor" /><circle cx="9" cy="18" r="1.2" fill="currentColor" /><circle cx="15" cy="18" r="1.2" fill="currentColor" /></>);
export const Plus = mk(<path d="M12 5v14M5 12h14" />);
export const ListPlus = mk(<><path d="M4 6h16M4 11h11M4 16h7" /><path d="M17.500 13.500v7M14 17h7" /></>);
export const Lock = mk(<><rect x="5" y="11" width="14" height="9" rx="2" /><path d="M8 11V8a4 4 0 0 1 8 0v3" /></>);
export const Checked = mk(<><circle cx="12" cy="12" r="9" fill="currentColor" stroke="none" /><path d="M8 12.300l2.800 2.800L16 9.500" stroke="var(--color-on-accent)" strokeWidth={2} /></>);
export const Unchecked = mk(<circle cx="12" cy="12" r="8.500" />);
export const Sliders = mk(<><path d="M6 4v5M6 14v6M12 4v9M12 18v2M18 4v2M18 11v9" /><circle cx="6" cy="11.500" r="2.200" /><circle cx="12" cy="15.500" r="2.200" /><circle cx="18" cy="8.500" r="2.200" /></>);
export const Pencil = mk(<path d="M4 20l1-4.500L16 4.500a1.800 1.800 0 0 1 2.600 0l.9.9a1.800 1.800 0 0 1 0 2.600L8.500 19zM14 6.500l3.500 3.500" />);
export const Trash = mk(<><path d="M4.500 7h15M9.500 7V4.500h5V7M6.500 7l1 13h9l1-13" /><path d="M10.300 11v5.500M13.700 11v5.500" /></>);
