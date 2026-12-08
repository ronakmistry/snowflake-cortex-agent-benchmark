# Four-channel Snowflake timing benchmark

December 7, 2026. Three sequential passes used the same named Cortex Agent, `STREAMING_DEMO.ANALYTICS.STREAMING_ANALYST`, with Cortex Analyst on the same warehouse. Snowflake query history confirmed the same read-only demo role for the SQL generated in all 12 timed runs.

> How many watchlist adds did each subscription plan record in November 2026 UTC?

Every timed run matched the SQL baseline. Standard had **690**, Basic **329**, and Premium **324**, for a total of **1,343**.

## Results

All times are in seconds. The end-to-end columns subtract the observed one-time approval wait in Claude.

| Channel | Pass 1 | Pass 2 | Pass 3 | Median end to end | Median Snowflake agent | Median outside agent |
|---|---:|---:|---:|---:|---:|---:|
| Snowflake CoWork | 13.90 | 12.63 | 12.10 | **12.63** | 11.42 | 1.30 |
| Direct REST | 25.37 | 14.54 | 11.21 | **14.54** | 11.66 | 2.88 |
| Snowflake CLI | 12.52 | 25.94 | 20.18 | **20.18** | 15.32 | 4.87 |
| Claude Snowflake connector | 35.39 | 25.34 | 24.35 | **25.34** | 11.24 | 14.66 |

CoWork had the shortest median end-to-end time at **12.63 s**. Claude took **25.34 s** after approval wait was removed, about twice as long. Their median Snowflake agent request times were close at **11.42 s** and **11.24 s**, respectively. Agent request time varied from **9.41 s to 17.97 s** across all runs, and Snowflake CLI had the longest median agent request.

## Individual measurements

| Pass | Channel in execution order | Wall clock | Approval wait | Adjusted end to end | Snowflake agent | Planning and response spans | SQL execution span |
|---:|---|---:|---:|---:|---:|---:|---:|
| 1 | Direct REST | 25.37 | — | 25.37 | 17.57 | 13.79 | 0.22 |
| 1 | Snowflake CLI | 12.52 | — | 12.52 | 9.41 | 6.81 | 0.36 |
| 1 | Snowflake CoWork | 13.90 | — | 13.90 | 12.29 | 7.90 | 1.76 |
| 1 | Claude Snowflake connector | 46.95 | 11.56 | 35.39 | 17.79 | 14.50 | 0.45 |
| 2 | Snowflake CoWork | 12.63 | — | 12.63 | 11.42 | 8.43 | 0.24 |
| 2 | Claude Snowflake connector | 25.64 | 0.30 | 25.34 | 10.68 | 7.82 | 0.28 |
| 2 | Snowflake CLI | 25.94 | — | 25.94 | 17.97 | 15.25 | 0.36 |
| 2 | Direct REST | 14.54 | — | 14.54 | 11.66 | 8.24 | 0.71 |
| 3 | Direct REST | 11.21 | — | 11.21 | 9.48 | 7.01 | 0.37 |
| 3 | Snowflake CLI | 20.18 | — | 20.18 | 15.32 | 12.56 | 0.30 |
| 3 | Claude Snowflake connector | 24.65 | 0.30 | 24.35 | 11.24 | 8.81 | 0.27 |
| 3 | Snowflake CoWork | 12.10 | — | 12.10 | 10.80 | 8.36 | 0.24 |

## Timing boundaries

- **REST and CLI** were timed from local process launch to exit, including connection setup. Direct REST’s HTTP-only times were **18.86 s**, **13.07 s**, and **10.22 s**, with a median of **13.07 s**. CLI used the non-streaming `DATA_AGENT_RUN` wrapper.
- **CoWork and Claude** were timed from submission in an already signed-in browser to observed completion. Claude used Opus 5.5 Medium in Manual mode and called Streaming Analyst. The timer subtracts only the interval from detection of the permission prompt to the one-time approval. Claude added parentheses around “UTC” when calling the tool and added “Return the count per plan” on pass two. The submitted question stayed the same on all four channels.
- **Snowflake agent time** comes from the request trace. The planning, response, and SQL spans shown account for part of that request. Outside-agent time is the median of the per-run adjusted wall clock minus the corresponding Snowflake agent duration. This can include connection setup, network time, and client processing. [Snowflake trace timing documentation](https://docs.snowflake.com/en/developer-guide/cortex-ai-cookbook/diagnose-agent-requests)

One extra Claude attempt was excluded after the browser timer missed completion. The report uses three timed runs per channel. These results describe one question on one account.
