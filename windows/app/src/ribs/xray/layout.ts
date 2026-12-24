/** Where everything is on Home's light table for a page this wide (Mac: RibsLayout). The mockup is 1280 units wide. */
export interface TableLayout { u: number; ox: number; titleX: number; titleY: number; titleWidth: number; titleSize: number; artistSize: number; actionsY: number; tallyX: number; spineY: number; height: number }

/** `tally`: the days until the New Year stand beside the title; `words`: how tall the title and the artist are, CSS pixels. */
export function tableLayout(width: number, tally: boolean, words: number): TableLayout {
  const u = Math.min(1.3, Math.max(0.6, width / 1280)), ox = Math.max(0, (width - 1280 * u) / 2);
  // below the captions of the tallest film, which do not shrink with the page
  const titleY = Math.max(292 * u, 244 * u + Math.max(17 * u, 13.5) * 1.2 + Math.max(15 * u, 12.5) * 1.25 + 6);
  const actionsY = Math.max(464 * u, titleY + words + 14), spineY = Math.max(548 * u, actionsY + 46 + 34);
  return { u, ox, titleX: ox + 588 * u, titleY, titleWidth: (tally ? 448 : 660) * u, titleSize: Math.max(56, 92 * u), artistSize: Math.max(23, 34 * u), actionsY, tallyX: ox + 1052 * u, spineY, height: spineY + 88 * u + 24 };
}
