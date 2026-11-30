# Flag change audit logs

The Configurator, advanced editor and scheduler share the flagd UI storage process. After an accepted change has been written to disk, the audit module emits an OTLP HTTP log to the Demo Collector. Starting the UI reads the file without emitting a change. Rejected inputs and writes that leave the configuration unchanged produce no audit event.

Run the Demo with its observability layer and rebuild flagd-ui from this checkout. The app uses `OTEL_EXPORTER_OTLP_LOGS_ENDPOINT` if supplied, or appends `/v1/logs` to `OTEL_EXPORTER_OTLP_ENDPOINT`. Set `DEPLOYMENT_ENVIRONMENT_NAME` in the flagd UI container to label the deployment. It defaults to `demo`. The Collector's existing logs pipeline exports the records to its `otel-logs-*` OpenSearch indices.

If the Demo is already running with the base, observability, and extras Compose files, rebuild and recreate only the UI using the same files.

```sh
docker compose -f compose.yaml -f compose.observability.yaml -f compose.extras.yaml up -d --build --no-deps flagd-ui
```

The body is JSON, with a versioned envelope and the accepted timestamp in UTC. The subsystem logs a fixed set of Demo flag keys and known toggle or numeric variant labels. A null variant means the previous or new value is unknown, absent, or outside that safe set. The flag payload, targeting rules, credentials, and user attributes are excluded.

```json
{
  "event": "feature_flag.configuration_changed",
  "version": 1,
  "event_id": "0123456789abcdef0123456789abcdef",
  "timestamp": "2026-11-30T02:00:00Z",
  "environment": "demo",
  "flag_key": "paymentFailure",
  "action": "updated",
  "previous_variant": "off",
  "new_variant": "25%"
}
```

In OpenSearch, filter `resource.service.name.keyword` to `flagd-ui` and match the phrase `feature_flag.configuration_changed` in `body`. Use the original event timestamp and ID for correlation.

The event records a persisted Configurator change. There is no acknowledgement from the flag evaluator or an application using it. Requests that edit the file directly bypass this hook. Delivery is best effort and bounded. Collector outages or an abrupt process stop can drop events without rolling back the flag configuration.
