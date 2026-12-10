# Cohesity DataProtect Multi-Cluster Dashboard for Grafana (Prometheus)

Warning: this code is provided on a best effort basis and is not in any way officially supported or sanctioned by Cohesity. The code is intentionally kept simple to retain value as example code. The code in this repository is provided as-is and the author accepts no liability for damages resulting from its use.

This Grafana dashboard displays the status of any number of Cohesity DataProtect clusters, connected directly or through Helios: storage capacity, node count and status, write throughput, the status of each protection group's last run, and open critical and warning alerts. A small Prometheus exporter queries the clusters and Prometheus stores the results, so no API key or sidecar web service is needed in Grafana.

![dashboard](../../../../images/cohesity-exporter-1.png)

The dashboard is driven by Grafana variables (data source, exporter job and cluster), so one dashboard covers the whole fleet, and a per-cluster section repeats once for each cluster you select.

## Get the Files

Save these files to your local machine:

* `grafana/cohesity-dataprotect-dashboard.json`
* `exporter/cohesity_exporter.py`
* `exporter/pyhesity.py` (a copy is included; you can also download the latest from the community-automation-samples repository)
* `exporter/config.example.yaml`
* `exporter/requirements.txt`
* `exporter-go/cohesity_exporter-linux-amd64` (optional: the same exporter as a single Linux binary, see [Go Exporter](#go-exporter-alternative))

## Create a Prometheus Data Source in Grafana

Configure the data source to point to your Prometheus instance, e.g. <http://localhost:9090>

## Setup the Prometheus Exporter

The exporter authenticates to each cluster (or to Helios), collects the metrics below, and refreshes its data in the background (every 60 seconds by default). Prometheus scrapes are served from this cache, so they are always fast and a slow cluster never delays the others.

Install the required python modules:

```bash
pip3 install -r requirements.txt
```

Create a config file from the example and list your clusters:

```bash
cp config.example.yaml config.yaml
```

```yaml
listen_port: 9792
scrape_interval: 180         # seconds between polls of each target
request_timeout: 180         # seconds per Cohesity API call
alerts_lookback_days: 365    # only count open alerts from the last N days
throughput_window_minutes: 180
resource_window_minutes: 180      # window for the CPU and memory usage queries

clusters:
  # direct connection to a cluster VIP with a cluster API key
  - vip: cohesity-dc1.example.com
    api_key_env: COHESITY_DC1_API_KEY

  # Helios: one API key, many clusters
  - vip: helios.cohesity.com
    helios: true
    api_key_env: HELIOS_API_KEY
    # helios_clusters: [dc3, dc4]     # omit to export every registered cluster
```

Provide the API keys as environment variables and run the exporter:

```bash
export COHESITY_DC1_API_KEY=<cluster-api-key>
export HELIOS_API_KEY=<helios-api-key>
python3 cohesity_exporter.py --config config.yaml
```

### Parameters

| Parameter | Description | Default |
| --- | --- | --- |
| -c, --config | Path to the YAML config file | config.yaml |
| -p, --port | Port to serve metrics on (overrides listen_port) | 9792 |
| -i, --interval | Seconds between polls (overrides scrape_interval) | 180 |
| -v, --verbose | Debug logging | off |

### Cluster Entries

| Key | Description | Default |
| --- | --- | --- |
| vip | Cluster VIP or DNS name, or helios.cohesity.com | required |
| api_key_env | Name of an environment variable holding the API key (preferred) | none |
| api_key | API key written directly in the file | none |
| name | Override the `cluster` label (direct clusters only) | the cluster's own name |
| helios | Set to true when vip is Helios | false |
| helios_clusters | Restrict a Helios entry to these cluster names | all registered clusters |
| username, domain | Passed to pyhesity (not used by API key authentication) | helios, local |

The API key only needs read access: CLUSTER_VIEW, PROTECTION_VIEW and ALERT_VIEW.

API keys are passed to pyhesity through an environment variable, so they are not written to `~/.pyhesity` or the pyhesity password file.

### Run as a Service

You can set up the exporter to run as a service:

example: /lib/systemd/system/cohesity-exporter.service

```bash
[Unit]
Description=Cohesity Prometheus Exporter Service
After=network-online.target

[Service]
Type=simple
WorkingDirectory=/opt/cohesity-exporter
EnvironmentFile=/etc/cohesity-exporter.env
ExecStart=/usr/bin/python3 /opt/cohesity-exporter/cohesity_exporter.py --config /opt/cohesity-exporter/config.yaml
Restart=on-failure

[Install]
WantedBy=multi-user.target
```

example: /etc/cohesity-exporter.env (readable only by root)

```bash
COHESITY_DC1_API_KEY=<cluster-api-key>
HELIOS_API_KEY=<helios-api-key>
```

### Run in Docker

A Dockerfile is included:

```bash
cd exporter
docker build -t cohesity-exporter .
docker run -d -p 9792:9792 \
  -v $PWD/config.yaml:/etc/cohesity/config.yaml:ro \
  -e COHESITY_DC1_API_KEY=<cluster-api-key> \
  cohesity-exporter
```

### Go Exporter (alternative)

`exporter-go/` contains the same exporter built in Go as a single, statically linked Linux (amd64) binary. It needs no Python, pip packages or pyhesity. It uses the same `config.yaml`, the same command line options, the same API key environment variables and exports the same metrics, so the dashboard, scrape config and alert rules work unchanged. Use either exporter, not both against the same port.

```bash
chmod +x cohesity_exporter-linux-amd64
export COHESITY_DC1_API_KEY=<cluster-api-key>
export HELIOS_API_KEY=<helios-api-key>
./cohesity_exporter-linux-amd64 -c config.yaml
```

Options (the long form of each also works, e.g. `--config`):

| Option | Description | Default |
| --- | --- | --- |
| -c | Path to the YAML config file | config.yaml |
| -p | Port to serve metrics on (overrides listen_port) | 9792 |
| -i | Seconds between polls (overrides scrape_interval) | 180 |
| -v | Debug logging | off |

To run it as a service, use the systemd unit above and change `ExecStart` to:

```bash
ExecStart=/opt/cohesity-exporter/cohesity_exporter-linux-amd64 -c /opt/cohesity-exporter/config.yaml
```

Verify the download against `exporter-go/SHA256SUMS` (`sha256sum -c SHA256SUMS`). Only a Linux amd64 binary is included. The Go source is in `exporter-go/cohesity-go/` (the exporter is `cmd/cohesity_exporter` and `internal/exporter`). To rebuild:

```bash
cd exporter-go/cohesity-go
go test ./...
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags="-s -w" -o ../cohesity_exporter-linux-amd64 ./cmd/cohesity_exporter
```

### Add the Exporter to Prometheus

Add the exporter to your scrape configs in prometheus.yml:

```yaml
  - job_name: "cohesity"
    scrape_interval: 60s
    static_configs:
      - targets: ["localhost:9792"]
```

Validate and reload Prometheus (`promtool check config prometheus.yml`, then `kill -HUP $(pidof prometheus)` or `curl -X POST http://localhost:9090/-/reload` if started with `--web.enable-lifecycle`), then confirm the target is up under Status -> Targets.

## Import the Dashboard

In Grafana, go to Dashboards -> New -> Import and upload cohesity-dataprotect-dashboard.json. Select your Prometheus data source when prompted. The selection becomes the default for the dashboard's `datasource` variable, which you can still change later.

Dashboard variables:

| Variable | Description |
| --- | --- |
| datasource | Prometheus data source |
| job | Exporter job name (useful if you run more than one exporter) |
| cluster | One or more clusters, All by default |

Filtering is done only through the three variables above. Grafana's ad hoc "Filters" are deliberately disabled: they apply to every query on the data source, and most labels exist on only one metric (`status`, `severity`, `node_ip`, ...), so a filter such as `status = Succeeded` blanks every other panel. The dashboard turns off the per-cell "filter for value" buttons in its tables (Standard options > Ad-Hoc-filterable) and includes a hidden, empty Filters control with no usable keys, which only keeps Grafana from adding its own Filters bar. If a Filters bar still appears, open its settings and set Display to Hidden.

Dashboard sections:

* **Fleet overview**: clusters up and down, nodes down, critical and warning alerts, failed last runs, total, used and free capacity, a cluster summary table, and graphs of storage used, write throughput, CPU usage and memory usage by cluster. Down or disconnected clusters show a red DOWN status. The table is sorted by cluster name; click the Status header to bring down clusters to the top.
* **Protection and alert detail**: last run status across the selected clusters and open alerts by category.
* **Exporter health**: exporter scrape status, failing collectors, slowest cluster poll and last full pass time, a table listing which collector failed on which cluster, plus graphs of refresh duration by cluster, objects collected (nodes, protection groups, alerts) over time, and full pass duration against the poll interval.
* **Cluster: (one per selected cluster)**: status, used %, free space, nodes down, alerts, failed groups, write throughput, storage and throughput trends, last run status, CPU and memory usage graphs, and a node table.

## Metrics

All cluster metrics carry a `cluster` label.

| Metric | Description |
| --- | --- |
| cohesity_up | 1 if the cluster API answered on the last poll, otherwise 0. Includes Helios clusters that are disconnected from Helios |
| cohesity_cluster_info | Always 1. Labels: cluster_id, version, cluster_type |
| cohesity_cluster_storage_total_bytes | Total storage capacity in bytes |
| cohesity_cluster_storage_used_bytes | Used storage in bytes |
| cohesity_cluster_storage_free_bytes | Available storage in bytes |
| cohesity_cluster_nodes | Number of nodes |
| cohesity_cluster_nodes_up | Number of nodes reporting up |
| cohesity_cluster_stopped_services | Number of stopped cluster services |
| cohesity_node_up | 1 if the node answered the cluster status request. Labels: node_id, node_ip, hostname |
| cohesity_node_maintenance_mode | 1 if the node is in maintenance mode |
| cohesity_node_marked_for_removal | 1 if the node is marked for removal |
| cohesity_node_offline_disks | Number of offline disks on the node |
| cohesity_node_upgrade_in_progress | 1 if an upgrade is in progress on the node |
| cohesity_cluster_write_throughput_bytes_per_second | Most recent cluster write throughput |
| cohesity_cluster_cpu_usage_percent | Cluster CPU usage in percent (180 second average, most recent point) |
| cohesity_cluster_memory_usage_percent | Cluster memory usage in percent (180 second average, most recent point) |
| cohesity_protection_groups_by_last_run_status | Protection groups grouped by the status of their last run. Label: status (Succeeded, SucceededWithWarning, Failed, Running, Canceled, Missed, Skipped, NoRun, and any other status the cluster reports) |
| cohesity_protection_groups | Total protection groups |
| cohesity_protection_groups_paused | Paused protection groups |
| cohesity_alerts | Open alerts. Label: severity (critical, warning or info) |
| cohesity_alerts_by_category | Open critical and warning alerts by category. Labels: category, severity. Zero counts are omitted |
| cohesity_exporter_collector_success | 1 if the collector succeeded on the last poll. Label: collector (storage, nodes, throughput, resources, runs, alerts) |
| cohesity_exporter_poll_duration_seconds | How long the last poll of the cluster took |
| cohesity_exporter_last_success_timestamp_seconds | Unix time of the last successful poll |
| cohesity_exporter_objects_collected | Objects collected on the last poll. Labels: cluster, type (nodes, protection_groups, alerts). Only counts collectors that succeeded |
| cohesity_exporter_cycle_duration_seconds | How long the last full pass over all clusters of a target (cluster VIP or Helios) took. Label: target |
| cohesity_exporter_poll_interval_seconds | Configured `scrape_interval` |

Where the data comes from:

| Metric group | API endpoint |
| --- | --- |
| up, info | v1 `GET /public/cluster` |
| storage | v1 `GET /public/stats/storage` |
| nodes | v1 `GET /public/nodes` and `GET /public/cluster/status` |
| write throughput | v1 `GET /public/statistics/timeSeriesStats` (kNumBytesWritten) |
| CPU and memory usage | v2 `GET /stats/time-series-stats` (schemaName=kSentryClusterStats, kCpuUsagePct and kMemoryUsagePct, rollupFunction=kAverage, rollupIntervalSecs=180) |
| protection groups | v2 `GET /data-protect/protection-groups?includeLastRunInfo=true&isActive=true` |
| alerts | v2 `GET /alerts-summary?statesList=kOpen` |

Behavior when something fails:

* An unreachable cluster, or a Helios cluster that is disconnected from Helios, reports `cohesity_up 0` and no other metrics, so stale values are never shown.
* If a single collector fails (for example alerts), only that collector's metrics are missing and `cohesity_exporter_collector_success{collector="alerts"}` is 0.
* Clusters are polled one after another. After the exporter starts, clusters appear as each one finishes, so a large fleet takes a little while to fill in. Later polls keep each cluster's last result until it is refreshed.

## Alerting

Example Prometheus alert rules:

```yaml
groups:
  - name: cohesity
    rules:
      - alert: CohesityClusterDown
        expr: cohesity_up == 0
        for: 10m
      - alert: CohesityStorageFull
        expr: 100 * cohesity_cluster_storage_used_bytes / cohesity_cluster_storage_total_bytes > 90
        for: 30m
      - alert: CohesityNodeDown
        expr: cohesity_node_up == 0
        for: 10m
      - alert: CohesityCriticalAlerts
        expr: cohesity_alerts{severity="critical"} > 0
        for: 15m
      - alert: CohesityCollectorFailing
        expr: cohesity_exporter_collector_success == 0
        for: 15m
      - alert: CohesityExporterStale
        expr: time() - cohesity_exporter_last_success_timestamp_seconds > 600
```

## Notes

Some behavior comes from the API specs and should be confirmed against your own clusters:

* **Node up** is inferred. The API has no per-node up/down flag, so a node is reported up when it appears in the cluster status response with `inCluster` true.
* **CPU and memory usage** come from the v2 time series stats API for the cluster (`entityId` is the cluster ID) as percentages. The exporter reads the newest populated 180 second average within `resource_window_minutes`. Compare them with the cluster's own dashboard.
* **Write throughput** uses the same query as the earlier jsonExporter.py sample (`metricUnitType=5`, 180 second interval) but with `rollupFunction=rate`, so the value is bytes written per second. Compare it with the Cohesity UI.
* **Open alerts** are requested with `statesList=kOpen` within the last `alerts_lookback_days` days (default 365). Compare the counts with the open alerts in the Cohesity UI.
* **Protection groups** are requested with `isActive=true` and `isDeleted=false`, so inactive groups are not counted in any protection group metric.
* **Last run status** is read from `lastRun.localBackupInfo.status` of each protection group, falling back to `originalBackupInfo`, then to `archivalInfo.archivalTargetResults[].status` for Cloud Archive Direct (CAD) groups, which have no local backup. If a CAD run has several archival targets, the most severe status is reported. Groups that have never run are counted as `NoRun`.
* pyhesity keeps its connection in module-level state, so clusters are polled sequentially. Keep `scrape_interval` comfortably above the time a full poll takes (see `cohesity_exporter_cycle_duration_seconds` and the Exporter health section).

## Testing Without a Cluster

`tests/mock_cohesity.py` serves a small HTTPS mock of the endpoints above, and `tests/config.test.yaml` points the exporter at it. See the header of the mock for how to start it.
