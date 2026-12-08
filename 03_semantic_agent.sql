-- Apply after the deployment guard, with your deployment role and -D "warehouse=<name>".
CREATE OR REPLACE SEMANTIC VIEW STREAMING_DEMO.ANALYTICS.STREAMING_ENGAGEMENT
    TABLES (
        activity AS STREAMING_DEMO.ANALYTICS.ACTIVITY
            PRIMARY KEY (event_id)
            COMMENT = 'One row per playback attempt, like, or watchlist add.',
        movies AS STREAMING_DEMO.ANALYTICS.MOVIES
            PRIMARY KEY (movie_id)
            COMMENT = 'One row per fictional movie with a single primary genre.',
        viewers AS STREAMING_DEMO.ANALYTICS.VIEWERS
            PRIMARY KEY (viewer_id)
            COMMENT = 'One row per synthetic viewer profile.'
    )
    RELATIONSHIPS (
        activity_to_movie AS activity (movie_id) REFERENCES movies (movie_id),
        activity_to_viewer AS activity (viewer_id) REFERENCES viewers (viewer_id)
    )
    DIMENSIONS (
        movies.movie_id AS movies.movie_id,
        movies.title AS movies.title
            WITH SYNONYMS ('movie title', 'film title'),
        movies.genre AS movies.genre
            COMMENT = 'The primary genre of the movie.',
        viewers.region AS viewers.region
            COMMENT = 'The region associated with the viewer profile.',
        viewers.plan AS viewers.plan
            WITH SYNONYMS ('subscription tier'),
        activity.activity_date AS TO_DATE(activity.activity_at_utc)
            WITH SYNONYMS ('event date', 'watch date')
            COMMENT = 'Activity date in UTC.'
    )
    METRICS (
        activity.views AS COUNT(IFF(activity.is_qualified_view, 1, NULL))
            WITH SYNONYMS ('qualified views')
            COMMENT = 'Playback attempts with at least 30 seconds watched.',
        activity.completed_views AS COUNT(IFF(activity.is_completed_view, 1, NULL))
            COMMENT = 'Qualified views that reached at least 90 percent of the movie runtime.',
        activity.completion_rate AS COUNT(IFF(activity.is_completed_view, 1, NULL))
            / NULLIF(COUNT(IFF(activity.is_qualified_view, 1, NULL)), 0)
            COMMENT = 'Completed views divided by qualified views, as a fraction. NULL when there are zero qualified views.',
        activity.unique_viewers AS COUNT(DISTINCT IFF(activity.is_qualified_view, activity.viewer_id, NULL))
            COMMENT = 'Distinct viewer profiles with at least one qualified view in the group.',
        activity.watch_hours AS COALESCE(SUM(IFF(activity.is_qualified_view, activity.watched_seconds, 0)), 0) / 3600.0
            WITH SYNONYMS ('hours watched')
            COMMENT = 'Total seconds watched across qualified views divided by 3600.',
        activity.likes AS COUNT(IFF(activity.event_type = 'LIKE', 1, NULL))
            COMMENT = 'Count of like events.',
        activity.watchlist_adds AS COUNT(IFF(activity.event_type = 'WATCHLIST_ADD', 1, NULL))
            COMMENT = 'Count of watchlist add events.'
    )
    COMMENT = 'Movie-streaming engagement metrics over synthetic demo data.'
    AI_SQL_GENERATION 'Use the defined metrics for engagement questions and activity_date for UTC date filters. Calculate completion rate at the requested grouping level. For ranked movies, break ties by title and then movie ID in ascending order.'
    COPY GRANTS;

CREATE OR REPLACE AGENT STREAMING_DEMO.ANALYTICS.STREAMING_ANALYST
    PROFILE = '{"display_name": "Streaming Analyst"}'
    COPY GRANTS
    FROM SPECIFICATION
$$
models:
  orchestration: auto
orchestration:
  tool_not_accessible: reject
instructions:
  orchestration: >-
    Use streaming_engagement for every question that requires a number or ranking from
    the fictional streaming service. Use the semantic view's metric definitions and UTC
    activity dates. Ask the user to clarify if a requested metric is ambiguous.
  response: >-
    Answer concisely using the tool results. State the date range and units where relevant.
    Express completion rate as a percentage and report it as undefined when there are zero
    qualifying views. If the tool cannot answer, say what prevented the answer.
tools:
  - tool_spec:
      type: cortex_analyst_text_to_sql
      name: streaming_engagement
      description: >-
        Queries views, completion, unique viewers, watch hours, likes, and watchlist adds
        by movie, genre, viewer region, subscription plan, and UTC activity date.
tool_resources:
  streaming_engagement:
    semantic_view: STREAMING_DEMO.ANALYTICS.STREAMING_ENGAGEMENT
    execution_environment:
      type: warehouse
      warehouse: "<% warehouse %>"
      query_timeout: 60
$$;
