-- Run first, in the same Snowflake CLI session as the deployment files.
USE SECONDARY ROLES NONE;

EXECUTE IMMEDIATE $$
DECLARE
    wrong_context EXCEPTION (-20001, 'Expected the confirmed sandbox account, deployment role, and selected warehouse.');
    wrong_namespace EXCEPTION (-20002, 'Existing STREAMING_DEMO or ANALYTICS is not marked as this demo and owned by the deployment role.');
    wrong_owner EXCEPTION (-20003, 'One or more existing streaming demo objects are not owned by the deployment role.');
    show_id VARCHAR;
    conflicts NUMBER;
BEGIN
    IF (CURRENT_ROLE() <> '<% deploy_role %>'
        OR UPPER(CURRENT_ORGANIZATION_NAME() || '-' || CURRENT_ACCOUNT_NAME()) <> '<% account %>'
        OR COALESCE(CURRENT_WAREHOUSE(), '') <> '<% warehouse %>') THEN
        RAISE wrong_context;
    END IF;

    SHOW DATABASES LIKE 'STREAMING_DEMO';
    show_id := SQLID;
    SELECT COUNT(*) INTO :conflicts
    FROM TABLE(RESULT_SCAN(:show_id))
    WHERE "name" = 'STREAMING_DEMO'
        AND ("owner" IS DISTINCT FROM '<% deploy_role %>'
            OR "comment" IS DISTINCT FROM 'Synthetic streaming benchmark demo');
    IF (conflicts > 0) THEN
        RAISE wrong_namespace;
    END IF;

    CREATE DATABASE IF NOT EXISTS STREAMING_DEMO
        COMMENT = 'Synthetic streaming benchmark demo';

    SHOW SCHEMAS LIKE 'ANALYTICS' IN DATABASE STREAMING_DEMO;
    show_id := SQLID;
    SELECT COUNT(*) INTO :conflicts
    FROM TABLE(RESULT_SCAN(:show_id))
    WHERE "name" = 'ANALYTICS'
        AND ("owner" IS DISTINCT FROM '<% deploy_role %>'
            OR "comment" IS DISTINCT FROM 'Synthetic streaming benchmark demo');
    IF (conflicts > 0) THEN
        RAISE wrong_namespace;
    END IF;

    CREATE SCHEMA IF NOT EXISTS STREAMING_DEMO.ANALYTICS
        COMMENT = 'Synthetic streaming benchmark demo';

    SHOW TABLES IN SCHEMA STREAMING_DEMO.ANALYTICS;
    show_id := SQLID;
    SELECT COUNT(*) INTO :conflicts
    FROM TABLE(RESULT_SCAN(:show_id))
    WHERE "name" IN ('MOVIES', 'VIEWERS', 'ACTIVITY')
        AND "owner" IS DISTINCT FROM '<% deploy_role %>';
    IF (conflicts > 0) THEN
        RAISE wrong_owner;
    END IF;

    SHOW SEMANTIC VIEWS IN SCHEMA STREAMING_DEMO.ANALYTICS;
    show_id := SQLID;
    SELECT COUNT(*) INTO :conflicts
    FROM TABLE(RESULT_SCAN(:show_id))
    WHERE "name" = 'STREAMING_ENGAGEMENT' AND "owner" IS DISTINCT FROM '<% deploy_role %>';
    IF (conflicts > 0) THEN
        RAISE wrong_owner;
    END IF;

    SHOW AGENTS IN SCHEMA STREAMING_DEMO.ANALYTICS;
    show_id := SQLID;
    SELECT COUNT(*) INTO :conflicts
    FROM TABLE(RESULT_SCAN(:show_id))
    WHERE "name" = 'STREAMING_ANALYST' AND "owner" IS DISTINCT FROM '<% deploy_role %>';
    IF (conflicts > 0) THEN
        RAISE wrong_owner;
    END IF;

    RETURN 'Streaming demo namespace verified';
END;
$$;

USE SCHEMA STREAMING_DEMO.ANALYTICS;
