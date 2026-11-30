# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0

defmodule FlagdUi.FlagAudit do
  @moduledoc """
  Exports a bounded set of flag configuration changes via OTLP/HTTP.
  """

  require Logger

  @event "feature_flag.configuration_changed"
  @flags ~w(adFailure adHighCpu adManualGc aiRunawayAgent aiSlowResponse cartFailure
    cartMetricCardinalityOverflow emailMemoryLeak emitRawPii failedReadinessProbe imageSlowLoad
    intlShippingSlowdown kafkaConsumerDead kafkaQueueProblems loadGeneratorFloodHomepage
    paymentFailure paymentUnreachable productCatalogFailure productCatalogLockContention
    recommendationCacheFailure)

  def record(previous, current) do
    endpoint = System.get_env("OTEL_EXPORTER_OTLP_LOGS_ENDPOINT") || logs_endpoint()
    if endpoint do
      time = DateTime.utc_now()
      environment = System.get_env("DEPLOYMENT_ENVIRONMENT_NAME", "demo")
      old = Map.get(previous, "flags", %{})
      new = Map.get(current, "flags", %{})

      records =
        for key <- @flags, old[key] != new[key] do
          event = %{
            event: @event,
            version: 1,
            event_id: Base.encode16(:crypto.strong_rand_bytes(16), case: :lower),
            timestamp: DateTime.to_iso8601(time),
            environment: environment,
            flag_key: key,
            action: action(old[key], new[key]),
            previous_variant: variant(old[key]),
            new_variant: variant(new[key])
          }

          %{
            timeUnixNano: Integer.to_string(DateTime.to_unix(time, :nanosecond)),
            severityNumber: 9,
            severityText: "INFO",
            body: %{stringValue: Jason.encode!(event)}
          }
        end

      if records != [] do
        payload = %{
          resourceLogs: [
            %{
              resource: %{attributes: [
                %{key: "service.name", value: %{stringValue: "flagd-ui"}},
                %{key: "deployment.environment.name", value: %{stringValue: environment}}
              ]},
              scopeLogs: [%{scope: %{name: "flagd-ui.flag-audit"}, logRecords: records}]
            }
          ]
        }

        case Task.Supervisor.start_child(FlagdUi.FlagAuditTasks, fn -> export(endpoint, payload) end) do
          {:ok, _pid} -> :ok
          {:error, _reason} -> Logger.warning("Flag audit export capacity exhausted")
        end
      end
    end

    :ok
  end

  defp logs_endpoint do
    case System.get_env("OTEL_EXPORTER_OTLP_ENDPOINT") do
      nil -> nil
      url -> String.trim_trailing(url, "/") <> "/v1/logs"
    end
  end

  defp export(endpoint, payload) do
    case Req.post(endpoint, json: payload, retry: false, redirect: false, receive_timeout: 2_000,
           connect_options: [timeout: 1_000]) do
      {:ok, %{status: status}} when status in 200..299 -> :ok
      _ -> Logger.warning("Flag audit export failed")
    end
  end

  defp action(nil, _), do: "added"
  defp action(_, nil), do: "removed"
  defp action(_, _), do: "updated"

  defp variant(%{"targeting" => %{"if" => [_, on, _]}}), do: safe_variant(on)
  defp variant(%{"defaultVariant" => value}), do: safe_variant(value)
  defp variant(_), do: nil

  defp safe_variant(value) when is_binary(value) do
    # Permit only Demo toggle names and bounded numeric variant labels.
    if byte_size(value) <= 8 and Regex.match?(~r/\A(?:on|off|[0-9]{1,5}(?:%|sec|x))\z/, value),
      do: value
  end

  defp safe_variant(_), do: nil
end
