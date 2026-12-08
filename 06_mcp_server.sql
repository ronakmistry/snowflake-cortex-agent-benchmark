-- Run after 01_deploy_guard.sql in the same session.
CREATE OR REPLACE PROCEDURE STREAMING_DEMO.ANALYTICS.QUERY_STREAMING_DEMO(query_id VARCHAR)
COPY GRANTS
RETURNS VARIANT
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    unsupported_query EXCEPTION (-20001, 'Use Q1, Q2, Q3, or Q4 to choose a streaming demo query.');
    result ARRAY;
BEGIN
    -- Fixed SQL statements keep the endpoint scoped even for callers with other grants.
    CASE (query_id)
        WHEN 'Q1' THEN
            SELECT ARRAY_AGG(OBJECT_CONSTRUCT('title', title, 'views', views))
                WITHIN GROUP (ORDER BY views DESC, title, movie_id)
            INTO :result
            FROM (
                SELECT movie.movie_id, movie.title, COUNT(*) AS views
                FROM STREAMING_DEMO.ANALYTICS.ACTIVITY AS event
                JOIN STREAMING_DEMO.ANALYTICS.MOVIES AS movie USING (movie_id)
                WHERE event.activity_at_utc >= '2026-11-01'::TIMESTAMP_NTZ
                    AND event.activity_at_utc < '2026-12-01'::TIMESTAMP_NTZ
                    AND event.event_type = 'PLAYBACK' AND event.watched_seconds >= 30
                GROUP BY movie.movie_id, movie.title
                ORDER BY views DESC, movie.title, movie.movie_id
                LIMIT 5
            );
        WHEN 'Q2' THEN
            SELECT ARRAY_AGG(OBJECT_CONSTRUCT_KEEP_NULL(
                    'genre', genre, 'views', views, 'completed_views', completed_views,
                    'completion_rate', ROUND(completed_views / NULLIF(views, 0), 6)
                )) WITHIN GROUP (ORDER BY genre)
            INTO :result
            FROM (
                SELECT movie.genre,
                    COUNT(IFF(event.event_type = 'PLAYBACK' AND event.watched_seconds >= 30, 1, NULL)) AS views,
                    COUNT(IFF(event.event_type = 'PLAYBACK' AND event.watched_seconds >= 30
                        AND event.watched_seconds >= CEIL(0.9 * movie.runtime_seconds), 1, NULL)) AS completed_views
                FROM STREAMING_DEMO.ANALYTICS.ACTIVITY AS event
                JOIN STREAMING_DEMO.ANALYTICS.MOVIES AS movie USING (movie_id)
                WHERE event.activity_at_utc >= '2026-11-01'::TIMESTAMP_NTZ
                    AND event.activity_at_utc < '2026-12-01'::TIMESTAMP_NTZ
                GROUP BY movie.genre
            );
        WHEN 'Q3' THEN
            SELECT ARRAY_AGG(OBJECT_CONSTRUCT('month', activity_month, 'region', region, 'watch_hours', watch_hours))
                WITHIN GROUP (ORDER BY activity_month, region)
            INTO :result
            FROM (
                SELECT DATE_TRUNC('MONTH', event.activity_at_utc::DATE) AS activity_month,
                    viewer.region,
                    ROUND(SUM(IFF(event.event_type = 'PLAYBACK' AND event.watched_seconds >= 30,
                        event.watched_seconds, 0)) / 3600.0, 6) AS watch_hours
                FROM STREAMING_DEMO.ANALYTICS.ACTIVITY AS event
                JOIN STREAMING_DEMO.ANALYTICS.VIEWERS AS viewer USING (viewer_id)
                WHERE event.activity_at_utc >= '2026-10-01'::TIMESTAMP_NTZ
                    AND event.activity_at_utc < '2026-12-01'::TIMESTAMP_NTZ
                GROUP BY activity_month, viewer.region
            );
        WHEN 'Q4' THEN
            SELECT ARRAY_AGG(OBJECT_CONSTRUCT('plan', plan, 'watchlist_adds', watchlist_adds))
                WITHIN GROUP (ORDER BY plan)
            INTO :result
            FROM (
                SELECT viewer.plan, COUNT(IFF(event.event_type = 'WATCHLIST_ADD', 1, NULL)) AS watchlist_adds
                FROM STREAMING_DEMO.ANALYTICS.ACTIVITY AS event
                JOIN STREAMING_DEMO.ANALYTICS.VIEWERS AS viewer USING (viewer_id)
                WHERE event.activity_at_utc >= '2026-11-01'::TIMESTAMP_NTZ
                    AND event.activity_at_utc < '2026-12-01'::TIMESTAMP_NTZ
                GROUP BY viewer.plan
            );
        ELSE
            RAISE unsupported_query;
    END CASE;
    RETURN result;
END;
$$;

-- Replacing an MCP server clears its grants. Reapply 07_claude_access.sql if redeploying.
CREATE OR REPLACE MCP SERVER STREAMING_DEMO.ANALYTICS.STREAMING_ANALYST_MCP
FROM SPECIFICATION $$
tools:
  - name: streaming_analyst
    title: Streaming Analyst
    type: CORTEX_AGENT_RUN
    identifier: STREAMING_DEMO.ANALYTICS.STREAMING_ANALYST
    description: Use this tool for natural-language questions about views, completion, watch hours, likes, and watchlist adds in the fictional streaming service.
  - name: query_streaming_demo
    title: Query Streaming Demo with SQL
    type: GENERIC
    identifier: STREAMING_DEMO.ANALYTICS.QUERY_STREAMING_DEMO
    description: Run one predefined SQL baseline against the fictional streaming tables. Use this only when explicitly asked for the SQL baseline or a direct SQL cross-check.
    annotations:
      readOnlyHint: true
      destructiveHint: false
      openWorldHint: false
    config:
      type: procedure
      warehouse: "<% warehouse %>"
      query_timeout: 60
      input_schema:
        type: object
        properties:
          query_id:
            type: string
            enum: [Q1, Q2, Q3, Q4]
            description: Q1 November top five movies by views, Q2 November genre completion rates, Q3 October and November watch hours by region, Q4 November watchlist adds by plan.
        required: [query_id]
        additionalProperties: false
$$;

DESCRIBE MCP SERVER STREAMING_DEMO.ANALYTICS.STREAMING_ANALYST_MCP;
