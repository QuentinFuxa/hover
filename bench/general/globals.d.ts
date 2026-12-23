// What the bench page and its Playwright driver add to `window`, for `npm run typecheck`.
interface Window {
  /** Starts a scenario on the page (ui/workspace.mjs). */
  launch(ui: Record<string, any>): Promise<void>
  /** The page's observable state for the grader. */
  observe(): Record<string, any>
  /** Set while the research page can take a query. */
  navigate: ((query: string) => void) | null
  /** Exposed by browser.mjs: a cast lookup, from the bundled index or the web. */
  castSource(i: number): Promise<any>
  /** Set only if an injected script ran (test.mjs checks it never does). */
  injected?: boolean
}

/** Leaflet, loaded by a script tag in ui/index.html. */
declare const L: any
