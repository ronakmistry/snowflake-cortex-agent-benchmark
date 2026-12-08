"""Run the demo's four smoke questions through the named Cortex Agent REST API."""

import argparse
import json
import re
import sys
from pathlib import Path
from time import perf_counter

import requests
import snowflake.connector


AGENT_PATH = "/api/v2/databases/STREAMING_DEMO/schemas/ANALYTICS/agents/STREAMING_ANALYST:run"


def smoke_requests():
    sql = Path(__file__).with_name("05_agent_smoke.sql").read_text(encoding="utf-8")
    return {
        question_id: json.loads(body)
        for question_id, body in re.findall(
            r"SELECT '(Q[1-4])' AS QUESTION_ID,.*?\$\$(.*?)\$\$", sql, re.DOTALL
        )
    }


def stream_events(response):
    event = ""
    data = []
    for line in response.iter_lines(chunk_size=1, decode_unicode=True):
        if not line:
            if data:
                yield event, "\n".join(data)
            event, data = "", []
        elif line.startswith("event:"):
            event = line[6:].lstrip()
        elif line.startswith("data:"):
            data.append(line[5:].lstrip())


def sql_results(content):
    for item in content:
        if item["type"] == "tool_result":
            tool = item["tool_result"]
            for block in tool.get("content", []):
                payload = block.get("json", {})
                if isinstance(payload, dict) and "result_set" in payload:
                    result = payload["result_set"]
                    columns = [column["name"] for column in result["resultSetMetaData"]["rowType"]]
                    yield {
                        "query_id": payload.get("query_id"),
                        "columns": columns,
                        "rows": result["data"],
                        "truncated": payload.get("result_set_truncated", False),
                    }


def run_question(http, url, headers, body):
    started = perf_counter()
    first_text = None
    final = None
    done = False
    with http.post(
        url, headers=headers, json={**body, "stream": True}, stream=True,
        timeout=(10, 180), allow_redirects=False,
    ) as response:
        if response.status_code != 200:
            raise RuntimeError(f"Agent REST request returned HTTP {response.status_code}.")
        if response.headers.get("Content-Type", "").split(";", 1)[0] != "text/event-stream":
            raise RuntimeError("Agent REST request did not return an SSE stream.")
        response.encoding = "utf-8"
        request_id = response.headers.get("X-Snowflake-Request-Id")
        for event, data in stream_events(response):
            if event == "response.text.delta" and first_text is None and json.loads(data).get("text", "").strip():
                first_text = perf_counter() - started
            elif event == "response":
                final = json.loads(data)
            elif event == "error":
                raise RuntimeError(f"Agent returned an error event (code {json.loads(data).get('code', 'unknown')}).")
            elif event == "done" and data == "[DONE]":
                done = True
                break
    elapsed = perf_counter() - started
    if not done or final is None or final.get("status") not in (None, "completed"):
        raise RuntimeError("The agent stream ended without a completed response.")
    content = final["content"]
    results = list(sql_results(content))
    if not results or final.get("warnings"):
        raise RuntimeError("The agent did not complete cleanly with SQL tool results.")
    return {
        "request_id": request_id,
        "first_text_seconds": round(first_text, 3) if first_text is not None else None,
        "complete_seconds": round(elapsed, 3),
        "answer": "\n".join(item["text"] for item in content if item["type"] == "text"),
        "sql_results": results,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--connection", required=True, help="Existing Snowflake connection profile")
    parser.add_argument("--role", required=True, help="Unquoted Snowflake role name")
    parser.add_argument("--warehouse", required=True, help="Unquoted Snowflake warehouse name")
    parser.add_argument("--scope-oauth-role", action="store_true", help="Request the role explicitly with Snowflake browser OAuth")
    parser.add_argument("--question", choices=("Q1", "Q2", "Q3", "Q4"), action="append")
    args = parser.parse_args()
    role, warehouse = args.role.upper(), args.warehouse.upper()
    if any(not re.fullmatch(r"[A-Z_][A-Z0-9_$]*", name) for name in (role, warehouse)):
        parser.error("Use unquoted Snowflake identifiers for --role and --warehouse.")
    auth_options = {"oauth_scope": f"refresh_token session:role:{role}"} if args.scope_oauth_role else {}
    bodies = smoke_requests()
    try:
        with snowflake.connector.connect(
            connection_name=args.connection, role=role, warehouse=warehouse,
            login_timeout=30, **auth_options,
        ) as connection, requests.Session() as http:
            with connection.cursor() as cursor:
                cursor.execute("USE SECONDARY ROLES NONE")
                cursor.execute("SELECT CURRENT_ROLE(), CURRENT_WAREHOUSE()")
                if tuple(cursor.fetchone()) != (role, warehouse):
                    raise RuntimeError("Snowflake did not activate the requested role and warehouse.")
            host = connection.host.replace("_", "-")
            if not re.fullmatch(r"[A-Za-z0-9.-]+\.snowflakecomputing\.com", host):
                raise RuntimeError("The profile must resolve to a Snowflake account hostname.")
            if connection.rest is None or not connection.rest.token:
                raise RuntimeError("Snowflake did not return a session token.")
            headers = {
                "Authorization": f'Snowflake Token="{connection.rest.token}"',
                "Accept": "text/event-stream",
                "X-Snowflake-Role": role,
            }
            for question_id in args.question or bodies:
                result = run_question(http, f"https://{host}{AGENT_PATH}", headers, bodies[question_id])
                print(json.dumps({"question_id": question_id, "role": role, **result}), flush=True)
    except (RuntimeError, ValueError, requests.RequestException, snowflake.connector.Error) as error:
        print(f"REST smoke test failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
