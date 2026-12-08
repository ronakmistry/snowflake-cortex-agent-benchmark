-- Run in a verified demo session using the sandbox warehouse.

USE SECONDARY ROLES NONE;

SELECT CURRENT_ROLE() AS SESSION_ROLE;

SELECT 'Q1' AS QUESTION_ID,
    SNOWFLAKE.CORTEX.DATA_AGENT_RUN(
        'STREAMING_DEMO.ANALYTICS.STREAMING_ANALYST',
        $${"messages":[{"role":"user","content":[{"type":"text","text":"What were the five most viewed movies in November 2026 UTC, and how many views did each have? Break ties by title, then by movie ID."}]}],"stream":false}$$,
        TRUE
    ) AS AGENT_RESPONSE;

SELECT 'Q2' AS QUESTION_ID,
    SNOWFLAKE.CORTEX.DATA_AGENT_RUN(
        'STREAMING_DEMO.ANALYTICS.STREAMING_ANALYST',
        $${"messages":[{"role":"user","content":[{"type":"text","text":"What was the November 2026 UTC completion rate for each movie genre? Report each as a percentage to two decimal places."}]}],"stream":false}$$,
        TRUE
    ) AS AGENT_RESPONSE;

SELECT 'Q3' AS QUESTION_ID,
    SNOWFLAKE.CORTEX.DATA_AGENT_RUN(
        'STREAMING_DEMO.ANALYTICS.STREAMING_ANALYST',
        $${"messages":[{"role":"user","content":[{"type":"text","text":"How many watch hours did each viewer region record in October and November 2026 UTC? Show each month separately and round to two decimal places."}]}],"stream":false}$$,
        TRUE
    ) AS AGENT_RESPONSE;

SELECT 'Q4' AS QUESTION_ID,
    SNOWFLAKE.CORTEX.DATA_AGENT_RUN(
        'STREAMING_DEMO.ANALYTICS.STREAMING_ANALYST',
        $${"messages":[{"role":"user","content":[{"type":"text","text":"How many watchlist adds did each subscription plan record in November 2026 UTC?"}]}],"stream":false}$$,
        TRUE
    ) AS AGENT_RESPONSE;
