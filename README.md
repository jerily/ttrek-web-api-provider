# ttrek-web-api-provider

Private native package for ttrek.ai. Use an explicit mount ID with a dedicated prefix such as `/developer`. List existing public GET route IDs in `get_routes` for documentation and testing. Declare existing POST route IDs in the mount's `routes` or `keyed_routes` settings. Keep all three lists disjoint. Use `reads` for explicitly shared project tables and `counters` for individual `route-id:table` grants. All five settings use comma-separated strings and default to empty.

For example, mount `{"package":"ttrek-web-api-provider","id":"registry_api","prefix":"/developer"}` and configure this mount in `etc/config.ini`.

```ini
[mount@registry_api]
get_routes=capabilities,search,autocomplete,versions,languages,recipe
routes=batch-packages,batch-plan
reads=shared_recipes,telemetry_platforms
counters=batch-plan:package_download_counts
```

GETs retain ordinary app dispatch and gain no privileges. Named segments such as `/registry/:package_name` become required path parameters. Declare `operations.GET` to supply parameter schemas, query fields and examples. Omit the request body. The tools use separate route IDs for each method on a shared path.

The host validates the compiled policy with the deployment's own schema and dispatches the selected JSON POSTs without a member session. Only registered POSTs may omit Origin. A foreign or invalid Origin always fails. Keep credentials out of package settings and generated handlers.

A granted handler can call `api_provider increment [dict create pkg_id $pkg_id platform_id $platform_id]`. The table needs an auto-generated ID, one non-null unique key, and one non-null integer or bigint counter defaulting to zero. Key fields accept integer, bigint, boolean, varchar, date (`YYYY-MM-DD`) and timestamp (`YYYY-MM-DD HH:MM:SS`) values. The queue accepts at most 64 distinct keys. Only trusted host code can flush a queue after a validated HTTP 200 response.

## Optional tools

The host serves `openapi.json` and `try/<route-id>` under the mount prefix. Use `api_provider/operations` and `api_provider/try_request` to link them from generated pages. Both accept an optional `operation` route ID. Only a keyed operation displays a key input in the isolated tester. The `api_provider/keys` widget links owners to the Console from Preview when keyed routes exist.

The widgets automatically load `widgets.css` from the mount prefix. Override CSS custom properties on the app page or a wrapper. The standalone tester always loads its own trusted CSS.

```css
.ttrek-api {
  --ttrek-api-accent: #254ea5;
  --ttrek-api-get: #086657;
  --ttrek-api-radius: .6rem;
}
.ttrek-api-operation[data-method="GET"] { border-inline-start: 3px solid var(--ttrek-api-get); }
```

Style the operation cards, tester links and key management link with `.ttrek-api-operation`, `.ttrek-api-try` and `.ttrek-api-keys`. Additional variables include `--ttrek-api-post`, `--ttrek-api-text`, `--ttrek-api-muted`, `--ttrek-api-surface`, `--ttrek-api-border`, `--ttrek-api-gap`, `--ttrek-api-mono`, `--ttrek-api-code-bg` and `--ttrek-api-code-text`.

Use Console → API to issue, rotate or revoke one-route HTTPS bearer keys and view Live counter outcomes. Keep credentials out of configuration and fixtures. See `ttrek.ai/docs/api-provider.md` for the host contract, examples and publication checks.

## Local checks

Use a Tcl 9.1 runtime with the dependencies from `ttrek.json`. Run `make test TCLSH=/path/to/tclsh9.1` for the package and `node tests/tester.js` for the tester. The private host integration suite lives in `ttrek.ai/host-image/tests/api-provider.test` and can use SQLite or a disposable PostgreSQL database selected by `TTREK_TEST_API_POSTGRES`.
