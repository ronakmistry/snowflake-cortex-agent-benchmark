-- Run after the bootstrap script in the dedicated demo schema.
CREATE TABLE IF NOT EXISTS STREAMING_DEMO.ANALYTICS.MOVIES (
    MOVIE_ID NUMBER(38, 0) PRIMARY KEY,
    TITLE VARCHAR NOT NULL,
    GENRE VARCHAR NOT NULL,
    RUNTIME_SECONDS NUMBER(38, 0) NOT NULL
);

CREATE TABLE IF NOT EXISTS STREAMING_DEMO.ANALYTICS.VIEWERS (
    VIEWER_ID NUMBER(38, 0) PRIMARY KEY,
    REGION VARCHAR NOT NULL,
    PLAN VARCHAR NOT NULL
);

CREATE TABLE IF NOT EXISTS STREAMING_DEMO.ANALYTICS.ACTIVITY (
    EVENT_ID NUMBER(38, 0) PRIMARY KEY,
    MOVIE_ID NUMBER(38, 0) NOT NULL REFERENCES STREAMING_DEMO.ANALYTICS.MOVIES (MOVIE_ID),
    VIEWER_ID NUMBER(38, 0) NOT NULL REFERENCES STREAMING_DEMO.ANALYTICS.VIEWERS (VIEWER_ID),
    ACTIVITY_AT_UTC TIMESTAMP_NTZ NOT NULL,
    EVENT_TYPE VARCHAR NOT NULL,
    WATCHED_SECONDS NUMBER(38, 0),
    IS_QUALIFIED_VIEW BOOLEAN NOT NULL,
    IS_COMPLETED_VIEW BOOLEAN NOT NULL
);

-- The three overwrites are one transaction and affect only the demo tables.
EXECUTE IMMEDIATE $$
BEGIN
    BEGIN TRANSACTION;

    INSERT OVERWRITE INTO STREAMING_DEMO.ANALYTICS.MOVIES
    WITH movie_ids AS (
        SELECT ROW_NUMBER() OVER (ORDER BY SEQ4()) AS movie_id
        FROM TABLE(GENERATOR(ROWCOUNT => 60))
    )
    SELECT
        movie_id,
        IFF(
            movie_id = 60,
            'A Frame Out of Time',
            GET(
                ARRAY_CONSTRUCT(
                    'Amber', 'Broken', 'Copper', 'Distant', 'Electric',
                    'Fading', 'Glass', 'Hidden', 'Indigo', 'Jade'
                ),
                MOD(movie_id - 1, 10)
            )::VARCHAR || ' ' ||
            GET(
                ARRAY_CONSTRUCT('Harbor', 'Orchard', 'Signals', 'Crossing', 'Orbit', 'Lantern'),
                FLOOR((movie_id - 1) / 10)
            )::VARCHAR
        ) AS title,
        IFF(
            movie_id = 60,
            'Experimental',
            GET(
                ARRAY_CONSTRUCT('Drama', 'Comedy', 'Thriller', 'Sci-fi', 'Documentary'),
                MOD(movie_id - 1, 5)
            )::VARCHAR
        ) AS genre,
        IFF(movie_id = 1, 6000, 4800 + MOD(movie_id * 37, 61) * 60) AS runtime_seconds
    FROM movie_ids;

    INSERT OVERWRITE INTO STREAMING_DEMO.ANALYTICS.VIEWERS
    WITH viewer_ids AS (
        SELECT ROW_NUMBER() OVER (ORDER BY SEQ4()) AS viewer_id
        FROM TABLE(GENERATOR(ROWCOUNT => 500))
    ),
    assignments AS (
        SELECT
            viewer_id,
            ABS(MOD(HASH(viewer_id, 'region'), 4)) AS region_index,
            ABS(MOD(HASH(viewer_id, 'plan'), 100)) AS plan_bucket
        FROM viewer_ids
    )
    SELECT
        viewer_id,
        GET(
            ARRAY_CONSTRUCT('North America', 'Europe', 'Latin America', 'Asia Pacific'),
            region_index
        )::VARCHAR AS region,
        CASE
            WHEN plan_bucket < 25 THEN 'Basic'
            WHEN plan_bucket < 75 THEN 'Standard'
            ELSE 'Premium'
        END AS plan
    FROM assignments;

    INSERT OVERWRITE INTO STREAMING_DEMO.ANALYTICS.ACTIVITY
    WITH event_ids AS (
        SELECT ROW_NUMBER() OVER (ORDER BY SEQ4()) AS event_id
        FROM TABLE(GENERATOR(ROWCOUNT => 20000))
    ),
    buckets AS (
        SELECT
            event_id,
            IFF(event_id <= 6, 31, ABS(MOD(HASH(event_id, 'day'), 61))) AS day_offset,
            ABS(MOD(HASH(event_id, 'event_type'), 100)) AS event_type_bucket,
            ABS(MOD(HASH(event_id, 'movie_popularity'), 100)) AS movie_popularity_bucket,
            ABS(MOD(HASH(event_id, 'playback'), 100)) AS playback_bucket
        FROM event_ids
    ),
    events AS (
        SELECT
            event_id,
            CASE
                WHEN event_id <= 4 THEN 1
                WHEN event_id <= 6 THEN 60
                WHEN movie_popularity_bucket < 40 THEN
                    IFF(day_offset < 31, 1, 13) + ABS(MOD(HASH(event_id, 'featured_movie'), 6))
                ELSE 1 + ABS(MOD(HASH(event_id, 'catalog_movie'), 59))
            END AS movie_id,
            1 + ABS(MOD(HASH(event_id, 'viewer'), 500)) AS viewer_id,
            DATEADD(
                SECOND,
                day_offset * 86400 + ABS(MOD(HASH(event_id, 'time_of_day'), 86400)),
                '2026-10-01 00:00:00'::TIMESTAMP_NTZ
            ) AS activity_at_utc,
            CASE
                WHEN event_id <= 4 THEN 'PLAYBACK'
                WHEN event_id = 5 THEN 'LIKE'
                WHEN event_id = 6 THEN 'WATCHLIST_ADD'
                WHEN event_type_bucket < 75 THEN 'PLAYBACK'
                WHEN event_type_bucket < 87 THEN 'LIKE'
                ELSE 'WATCHLIST_ADD'
            END AS event_type,
            playback_bucket
        FROM buckets
    ),
    durations AS (
        SELECT
            events.*,
            movies.runtime_seconds,
            CASE
                WHEN event_type <> 'PLAYBACK' THEN NULL
                WHEN event_id = 1 THEN 29
                WHEN event_id = 2 THEN 30
                WHEN event_id = 3 THEN 5399
                WHEN event_id = 4 THEN 5400
                WHEN playback_bucket < 10 THEN ABS(MOD(HASH(event_id, 'quick_exit'), 30))
                WHEN playback_bucket < 45
                    + IFF(MOD(events.movie_id, 5) IN (0, 1), 10, 0)
                    + IFF(events.activity_at_utc >= '2026-11-01'::TIMESTAMP_NTZ, 5, 0)
                    THEN movies.runtime_seconds - ABS(MOD(
                        HASH(event_id, 'completed_duration'),
                        FLOOR(movies.runtime_seconds / 10) + 1
                    ))
                ELSE 30 + ABS(MOD(
                    HASH(event_id, 'partial_duration'),
                    CEIL(movies.runtime_seconds * 0.9) - 30
                ))
            END AS watched_seconds
        FROM events
        JOIN STREAMING_DEMO.ANALYTICS.MOVIES AS movies USING (movie_id)
    )
    SELECT
        event_id,
        movie_id,
        viewer_id,
        activity_at_utc,
        event_type,
        watched_seconds,
        COALESCE(watched_seconds >= 30, FALSE) AS is_qualified_view,
        COALESCE(watched_seconds >= 30 AND watched_seconds * 10 >= runtime_seconds * 9, FALSE)
            AS is_completed_view
    FROM durations;

    COMMIT;
EXCEPTION
    WHEN OTHER THEN
        ROLLBACK;
        RAISE;
END;
$$;
