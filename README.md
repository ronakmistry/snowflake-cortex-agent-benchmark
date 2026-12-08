# Snowflake Cortex Agent benchmark

Run the same question through Snowflake CoWork, the Snowflake CLI, the Cortex Agent REST API, and Claude’s Snowflake connector. Each path calls the same named Cortex Agent, **Streaming Agent**. Its SQL object identifier is `STREAMING_ANALYST`.

The demo seeds 60 fictional movies, 500 synthetic viewer profiles, and 20,000 activity events for October and November 2026 UTC. A semantic view defines views, completion, watch hours, likes, and watchlist adds. The [three-pass report](benchmark-results.md) includes the timings and how they were measured. [Expected SQL results](expected-results.json) covers the four smoke questions.

## Deploy the demo

Start with [Snowflake CLI](https://docs.snowflake.com/en/developer-guide/snowflake-cli/index), a connection profile for a sandbox account with Cortex Agents and Cortex Analyst available, and a warehouse your deployment role can use. The role needs `CREATE DATABASE` on the account and access to Cortex Agents and Cortex Analyst. The scripts create `STREAMING_DEMO.ANALYTICS` and check the account, role, warehouse, and ownership before replacing any demo data.

Use uppercase unquoted values for the role and warehouse and the uppercase `ORGANIZATION-ACCOUNT` form for the account identifier. Supply your own profile and identifiers.

```sh
connection=YOUR_SANDBOX_PROFILE
account=YOUR_ORGANIZATION-YOUR_ACCOUNT
deploy_role=YOUR_DEMO_DEPLOYMENT_ROLE
warehouse=YOUR_DEMO_WAREHOUSE

snow sql --connection "$connection" --role "$deploy_role" --warehouse "$warehouse" \
  --enhanced-exit-codes \
  -D "account=$account" -D "deploy_role=$deploy_role" -D "warehouse=$warehouse" \
  -f 01_deploy_guard.sql -f 02_seed.sql -f 03_semantic_agent.sql -f 04_validate.sql
```

If your local Snowflake OAuth profile needs an explicit role scope, pass `--oauth-scope "refresh_token session:role:$deploy_role"` to the CLI command. Use the role selected for that run in the scope. [Snowflake CLI role scopes](https://docs.snowflake.com/en/developer-guide/snowflake-cli/connecting/configure-connections#use-a-specific-role)

`04_validate.sql` checks the synthetic data and compares all seven semantic metrics against independent SQL. Rerunning the seed produces the same dataset.

## Ask the same question

> How many watchlist adds did each subscription plan record in November 2026 UTC?

Expect **Standard 690, Basic 329, Premium 324**. For a timing comparison, start a fresh conversation on each browser channel and use the same eligible role and warehouse on all four paths. If you provision the Claude reader role below, use that role for the other benchmark calls as well.

### Snowflake CoWork and CLI

In Snowsight, navigate to **Agent Studio → Streaming Agent → Preview → Preview in Snowflake CoWork**. Select the same role and warehouse you intend to use for the other calls. [Snowflake CoWork agent access](https://docs.snowflake.com/en/user-guide/snowflake-cortex/snowflake-cowork/deploy-agents)

The CLI runner submits four independent questions, including the benchmark question as Q4.

```sh
run_role="$deploy_role"

snow sql --connection "$connection" --role "$run_role" --warehouse "$warehouse" \
  --enhanced-exit-codes --format json -f 05_agent_smoke.sql
```

### Direct REST

Use Python with `snowflake-connector-python` and `requests` installed. The runner uses your existing Snowflake profile, keeps its session token in memory, and POSTs to the named agent’s streaming endpoint. Omit `--question` to run all four smoke questions. For Snowflake browser OAuth that requires an explicit role scope, add `--scope-oauth-role`.

```sh
python -m pip install snowflake-connector-python requests
python rest_smoke.py --connection "$connection" --role "$run_role" \
  --warehouse "$warehouse" --question Q4
```

Each JSON line includes the answer, the agent’s SQL result rows, and client-measured time to first text and stream completion after sign-in. [Cortex Agent Run API](https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-run)

### Optional Claude connector

First create the managed MCP server with the same deployment profile and role. It exposes `streaming_agent` and a read-only `query_streaming_demo` tool that accepts one of the four fixed baseline query IDs.

```sh
snow sql --connection "$connection" --role "$deploy_role" --warehouse "$warehouse" \
  --enhanced-exit-codes \
  -D "account=$account" -D "deploy_role=$deploy_role" -D "warehouse=$warehouse" \
  -f 01_deploy_guard.sql -f 06_mcp_server.sql
```

An administrator can then run the access script to grant the reader role to the user who will sign in from Claude and create the OAuth integration. The integration allows only `STREAMING_DEMO_CLAUDE_READER` and disables secondary roles. Use Claude’s callback URI if the client supplies a different one. Repeat this step if you replace the MCP server, since replacing it clears its grants.

```sh
admin_connection=YOUR_SANDBOX_ADMIN_PROFILE
admin_role=ACCOUNTADMIN
claude_user=YOUR_SNOWFLAKE_USER
oauth_redirect_uri=https://claude.ai/api/mcp/auth_callback

snow sql --connection "$admin_connection" --role "$admin_role" --enhanced-exit-codes \
  -D "account=$account" -D "admin_role=$admin_role" -D "warehouse=$warehouse" \
  -D "claude_user=$claude_user" -D "oauth_redirect_uri=$oauth_redirect_uri" \
  -f 07_claude_access.sql
```

In Claude’s Snowflake connector, enter `https://<your-account-host>/api/v2/databases/STREAMING_DEMO/schemas/ANALYTICS/mcp-servers/STREAMING_ANALYST_MCP` as the server URL. Retrieve the client ID and secret from an administrative Snowflake worksheet and paste the values directly into Claude. Select `STREAMING_DEMO_CLAUDE_READER` at consent if prompted. For the timed comparison, ask the benchmark question through Streaming Agent. [Snowflake-managed MCP and OAuth](https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-mcp)

```sql
SELECT SYSTEM$SHOW_OAUTH_CLIENT_SECRETS('STREAMING_DEMO_CLAUDE_OAUTH');
```
