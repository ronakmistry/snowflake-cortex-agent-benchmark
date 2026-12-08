-- Validate the raw seed before trusting its metrics.
EXECUTE IMMEDIATE $$
DECLARE
    invalid_seed EXCEPTION (-20002, 'Streaming seed failed a row count, grain, or event integrity check.');
    violations NUMBER;
BEGIN
    WITH checks AS (
        SELECT COUNT(*) <> 60 OR COUNT(DISTINCT movie_id) <> 60
            OR COUNT(DISTINCT title) <> 60 OR MIN(runtime_seconds) <= 0 AS failed
        FROM STREAMING_DEMO.ANALYTICS.MOVIES
        UNION ALL
        SELECT COUNT(*) <> 500 OR COUNT(DISTINCT viewer_id) <> 500
            OR COUNT(DISTINCT region) <> 4 OR COUNT(DISTINCT plan) <> 3
        FROM STREAMING_DEMO.ANALYTICS.VIEWERS
        UNION ALL
        SELECT COUNT(*) <> 20000 OR COUNT(DISTINCT event_id) <> 20000
            OR COUNT(DISTINCT DATE_TRUNC('MONTH', activity_at_utc)) <> 2
            OR COUNT(DISTINCT event_type) <> 3
        FROM STREAMING_DEMO.ANALYTICS.ACTIVITY
        UNION ALL
        SELECT COUNT(*) > 0
        FROM STREAMING_DEMO.ANALYTICS.ACTIVITY AS activity
        LEFT JOIN STREAMING_DEMO.ANALYTICS.MOVIES AS movies USING (movie_id)
        LEFT JOIN STREAMING_DEMO.ANALYTICS.VIEWERS AS viewers USING (viewer_id)
        WHERE movies.movie_id IS NULL
            OR viewers.viewer_id IS NULL
            OR activity.activity_at_utc < '2026-10-01'::TIMESTAMP_NTZ
            OR activity.activity_at_utc >= '2026-12-01'::TIMESTAMP_NTZ
            OR activity.event_type NOT IN ('PLAYBACK', 'LIKE', 'WATCHLIST_ADD')
            OR (
                activity.event_type = 'PLAYBACK'
                AND (activity.watched_seconds IS NULL
                    OR activity.watched_seconds NOT BETWEEN 0 AND movies.runtime_seconds)
            )
            OR (activity.event_type <> 'PLAYBACK' AND activity.watched_seconds IS NOT NULL)
            OR activity.is_qualified_view IS DISTINCT FROM IFF(
                activity.event_type = 'PLAYBACK' AND activity.watched_seconds >= 30, TRUE, FALSE
            )
            OR activity.is_completed_view IS DISTINCT FROM IFF(
                activity.event_type = 'PLAYBACK'
                    AND activity.watched_seconds >= 30
                    AND activity.watched_seconds >= CEIL(0.9 * movies.runtime_seconds), TRUE, FALSE
            )
        UNION ALL
        SELECT COUNT(*) <> 6
        FROM STREAMING_DEMO.ANALYTICS.ACTIVITY AS activity
        JOIN STREAMING_DEMO.ANALYTICS.MOVIES AS movies USING (movie_id)
        WHERE (
            activity.event_id BETWEEN 1 AND 4
            AND movies.runtime_seconds = 6000
            AND activity.event_type = 'PLAYBACK'
            AND DECODE(activity.event_id, 1, 29, 2, 30, 3, 5399, 4, 5400) = activity.watched_seconds
        ) OR (
            movies.genre = 'Experimental'
            AND (activity.event_id = 5 AND activity.event_type = 'LIKE'
                OR activity.event_id = 6 AND activity.event_type = 'WATCHLIST_ADD')
        )
        UNION ALL
        SELECT COUNT(*) <> 2
            OR COUNT(IFF(activity.event_type = 'PLAYBACK', 1, NULL)) <> 0
        FROM STREAMING_DEMO.ANALYTICS.ACTIVITY AS activity
        JOIN STREAMING_DEMO.ANALYTICS.MOVIES AS movies USING (movie_id)
        WHERE movies.genre = 'Experimental'
            AND activity.activity_at_utc >= '2026-11-01'::TIMESTAMP_NTZ
    )
    SELECT COUNT_IF(failed) INTO :violations FROM checks;

    IF (violations > 0) THEN
        RAISE invalid_seed;
    END IF;
END;
$$;

-- Return the four baseline answers and fail if any semantic row differs.
EXECUTE IMMEDIATE $$
DECLARE
    metrics_mismatch EXCEPTION (-20003, 'Semantic metrics differ from the independent raw SQL baselines.');
    validation_rows ARRAY;
    violations NUMBER;
    results RESULTSET;
BEGIN
    WITH raw_events AS (
        SELECT
            movies.movie_id,
            movies.title,
            movies.genre,
            activity.viewer_id,
            viewers.region,
            viewers.plan,
            activity.event_type,
            activity.watched_seconds,
            DATE_TRUNC('MONTH', activity.activity_at_utc::DATE) AS activity_month,
            activity.event_type = 'PLAYBACK' AND activity.watched_seconds >= 30 AS qualifies,
            activity.event_type = 'PLAYBACK'
                AND activity.watched_seconds >= 30
                AND activity.watched_seconds >= CEIL(0.9 * movies.runtime_seconds) AS completes
        FROM STREAMING_DEMO.ANALYTICS.ACTIVITY AS activity
        JOIN STREAMING_DEMO.ANALYTICS.MOVIES AS movies USING (movie_id)
        JOIN STREAMING_DEMO.ANALYTICS.VIEWERS AS viewers USING (viewer_id)
    ),
    expected_top_movies AS (
        SELECT movie_id, title, COUNT(*) AS views
        FROM raw_events
        WHERE activity_month = '2026-11-01'::DATE AND qualifies
        GROUP BY movie_id, title
        ORDER BY views DESC, title, movie_id
        LIMIT 5
    ),
    actual_top_movies AS (
        SELECT movie_id, title, views
        FROM SEMANTIC_VIEW(
            STREAMING_DEMO.ANALYTICS.STREAMING_ENGAGEMENT
            METRICS activity.views AS views
            DIMENSIONS movies.movie_id AS movie_id, movies.title AS title
            WHERE activity.activity_date >= '2026-11-01'::DATE
                AND activity.activity_date < '2026-12-01'::DATE
        )
        ORDER BY views DESC, title, movie_id
        LIMIT 5
    ),
    expected_completion AS (
        SELECT
            genre,
            COUNT(IFF(qualifies, 1, NULL)) AS views,
            COUNT(IFF(completes, 1, NULL)) AS completed_views,
            ROUND(completed_views / NULLIF(views, 0), 6) AS completion_rate
        FROM raw_events
        WHERE activity_month = '2026-11-01'::DATE
        GROUP BY genre
    ),
    actual_completion AS (
        SELECT genre, views, completed_views, ROUND(completion_rate, 6) AS completion_rate
        FROM SEMANTIC_VIEW(
            STREAMING_DEMO.ANALYTICS.STREAMING_ENGAGEMENT
            METRICS activity.views AS views, activity.completed_views AS completed_views,
                activity.completion_rate AS completion_rate
            DIMENSIONS movies.genre AS genre
            WHERE activity.activity_date >= '2026-11-01'::DATE
                AND activity.activity_date < '2026-12-01'::DATE
        )
    ),
    expected_watch_hours AS (
        SELECT
            activity_month,
            region,
            ROUND(SUM(IFF(qualifies, watched_seconds, 0)) / 3600.0, 6) AS watch_hours
        FROM raw_events
        GROUP BY activity_month, region
    ),
    actual_watch_hours AS (
        SELECT activity_month, region, ROUND(watch_hours, 6) AS watch_hours
        FROM SEMANTIC_VIEW(
            STREAMING_DEMO.ANALYTICS.STREAMING_ENGAGEMENT
            METRICS activity.watch_hours AS watch_hours
            DIMENSIONS DATE_TRUNC('MONTH', activity.activity_date) AS activity_month,
                viewers.region AS region
            WHERE activity.activity_date >= '2026-10-01'::DATE
                AND activity.activity_date < '2026-12-01'::DATE
        )
    ),
    expected_watchlists AS (
        SELECT plan, COUNT(IFF(event_type = 'WATCHLIST_ADD', 1, NULL)) AS watchlist_adds
        FROM raw_events
        WHERE activity_month = '2026-11-01'::DATE
        GROUP BY plan
    ),
    actual_watchlists AS (
        SELECT plan, watchlist_adds
        FROM SEMANTIC_VIEW(
            STREAMING_DEMO.ANALYTICS.STREAMING_ENGAGEMENT
            METRICS activity.watchlist_adds AS watchlist_adds
            DIMENSIONS viewers.plan AS plan
            WHERE activity.activity_date >= '2026-11-01'::DATE
                AND activity.activity_date < '2026-12-01'::DATE
        )
    ),
    expected_viewers_and_likes AS (
        SELECT
            COUNT(DISTINCT IFF(qualifies, viewer_id, NULL)) AS unique_viewers,
            COUNT(IFF(event_type = 'LIKE', 1, NULL)) AS likes
        FROM raw_events
    ),
    actual_viewers_and_likes AS (
        SELECT unique_viewers, likes
        FROM SEMANTIC_VIEW(
            STREAMING_DEMO.ANALYTICS.STREAMING_ENGAGEMENT
            METRICS activity.unique_viewers AS unique_viewers, activity.likes AS likes
        )
    ),
    comparisons AS (
        SELECT
            '1. November top movies by views' AS prompt,
            ROW_NUMBER() OVER (ORDER BY expected.views DESC, expected.title, expected.movie_id) AS position,
            OBJECT_CONSTRUCT('title', expected.title, 'views', expected.views) AS baseline,
            expected.title IS NOT DISTINCT FROM actual.title
                AND expected.views IS NOT DISTINCT FROM actual.views AS matches
        FROM expected_top_movies AS expected
        FULL OUTER JOIN actual_top_movies AS actual USING (movie_id)
        UNION ALL
        SELECT
            '2. November completion rate by genre',
            ROW_NUMBER() OVER (ORDER BY expected.genre),
            OBJECT_CONSTRUCT_KEEP_NULL(
                'genre', expected.genre,
                'views', expected.views,
                'completed_views', expected.completed_views,
                'completion_rate', expected.completion_rate
            ),
            expected.genre IS NOT DISTINCT FROM actual.genre
                AND expected.views IS NOT DISTINCT FROM actual.views
                AND expected.completed_views IS NOT DISTINCT FROM actual.completed_views
                AND expected.completion_rate IS NOT DISTINCT FROM actual.completion_rate
        FROM expected_completion AS expected
        FULL OUTER JOIN actual_completion AS actual USING (genre)
        UNION ALL
        SELECT
            '3. October and November watch hours by region',
            ROW_NUMBER() OVER (ORDER BY expected.activity_month, expected.region),
            OBJECT_CONSTRUCT(
                'month', expected.activity_month, 'region', expected.region, 'watch_hours', expected.watch_hours
            ),
            expected.region IS NOT DISTINCT FROM actual.region
                AND expected.watch_hours IS NOT DISTINCT FROM actual.watch_hours
        FROM expected_watch_hours AS expected
        FULL OUTER JOIN actual_watch_hours AS actual USING (activity_month, region)
        UNION ALL
        SELECT
            '4. November watchlist adds by plan',
            ROW_NUMBER() OVER (ORDER BY expected.plan),
            OBJECT_CONSTRUCT('plan', expected.plan, 'watchlist_adds', expected.watchlist_adds),
            expected.plan IS NOT DISTINCT FROM actual.plan
                AND expected.watchlist_adds IS NOT DISTINCT FROM actual.watchlist_adds
        FROM expected_watchlists AS expected
        FULL OUTER JOIN actual_watchlists AS actual USING (plan)
        UNION ALL
        SELECT
            '5. Overall unique viewers and likes',
            1,
            OBJECT_CONSTRUCT('unique_viewers', expected.unique_viewers, 'likes', expected.likes),
            expected.unique_viewers IS NOT DISTINCT FROM actual.unique_viewers
                AND expected.likes IS NOT DISTINCT FROM actual.likes
        FROM expected_viewers_and_likes AS expected
        FULL OUTER JOIN actual_viewers_and_likes AS actual ON TRUE
    )
    SELECT
        ARRAY_AGG(OBJECT_CONSTRUCT('prompt', prompt, 'position', position, 'baseline', baseline))
            WITHIN GROUP (ORDER BY prompt, position),
        COUNT(IFF(NOT matches, 1, NULL))
    INTO :validation_rows, :violations
    FROM comparisons;

    IF (violations > 0) THEN
        RAISE metrics_mismatch;
    END IF;

    results := (
        SELECT value:prompt::VARCHAR AS prompt, value:baseline AS expected
        FROM TABLE(FLATTEN(INPUT => :validation_rows))
        ORDER BY index
    );
    RETURN TABLE(results);
END;
$$;
