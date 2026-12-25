export type ToolMetrics = {
  readonly tool: string;
  readonly calls: number;
  readonly failures: number;
  readonly average_ms: number;
  readonly longest_ms: number;
};

type Row = { calls: number; failures: number; totalMs: number; longestMs: number };

/** How often each tool ran since the start, and how long it took. */
export class Metrics {
  private readonly rows = new Map<string, Row>();

  record(tool: string, ok: boolean, ms: number): void {
    const row = this.rows.get(tool) ?? { calls: 0, failures: 0, totalMs: 0, longestMs: 0 };
    row.calls += 1;
    if (!ok) row.failures += 1;
    row.totalMs += ms;
    row.longestMs = Math.max(row.longestMs, ms);
    this.rows.set(tool, row);
  }

  /** The tools that ran, the slowest average first. */
  list(): ToolMetrics[] {
    return [...this.rows]
      .map(([tool, { calls, failures, totalMs, longestMs }]) => ({
        tool,
        calls,
        failures,
        average_ms: Math.round(totalMs / calls),
        longest_ms: Math.round(longestMs),
      }))
      .sort((a, b) => b.average_ms - a.average_ms || a.tool.localeCompare(b.tool));
  }
}
