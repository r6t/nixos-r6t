{ lib, settings, datasourceUids ? { prometheus = "prometheus"; loki = "loki"; } }:
let
  colors = (import ../../../lib/palette.nix).hex;
  prom = { type = "prometheus"; uid = datasourceUids.prometheus; };
  loki = { type = "loki"; uid = datasourceUids.loki; };
  target = index: value: {
    refId = builtins.elemAt [ "A" "B" "C" "D" "E" "F" "G" "H" ] index;
    expr = if builtins.isString value then value else value.expr;
    legendFormat = if builtins.isString value then "__auto" else value.legend;
  };
  panel = id: type: title: x: y: w: h: expressions: unit: {
    inherit id type title;
    datasource = prom;
    gridPos = { inherit x y w h; };
    targets = lib.imap0 target expressions;
    fieldConfig = {
      defaults = {
        inherit unit;
        color = { mode = "palette-classic"; };
        decimals = 1;
        custom = {
          drawStyle = "line";
          lineWidth = 2;
          fillOpacity = 12;
          showPoints = "never";
          spanNulls = false;
        };
      };
      overrides = [ ];
    };
    options = {
      legend = { displayMode = "table"; placement = "bottom"; calcs = [ "lastNotNull" "max" ]; };
      tooltip = { mode = "multi"; sort = "desc"; };
      reduceOptions = { calcs = [ "lastNotNull" ]; fields = ""; values = false; };
      colorMode = "value";
      graphMode = "area";
      orientation = "auto";
    };
  };
  row = id: title: y: { inherit id title; type = "row"; collapsed = false; gridPos = { x = 0; inherit y; w = 24; h = 1; }; };
  text = id: title: y: content: {
    inherit id title;
    type = "text";
    gridPos = { x = 0; inherit y; w = 24; h = 4; };
    options = { mode = "markdown"; inherit content; };
  };
  stat = id: title: x: y: w: expressions: unit: (panel id "stat" title x y w 4 expressions unit) // {
    targets = lib.imap0 (i: expr: (target i expr) // { instant = true; }) expressions;
  };
  health = id: title: x: y: w: expressions: unit:
    let widget = stat id title x y w expressions unit; in
    widget // {
      fieldConfig = widget.fieldConfig // {
        defaults = widget.fieldConfig.defaults // {
          color.mode = "thresholds";
          thresholds = { mode = "absolute"; steps = [{ color = colors.pink; value = null; } { color = colors.green; value = 1; }]; };
          mappings = [{ type = "value"; options = { "0" = { text = "FAILED"; }; "1" = { text = "OK"; }; }; }];
        };
      };
    };
  age = id: title: x: y: w: expressions: unit:
    let widget = stat id title x y w expressions unit; in
    widget // {
      fieldConfig = widget.fieldConfig // {
        defaults = widget.fieldConfig.defaults // {
          color.mode = "thresholds";
          thresholds = { mode = "absolute"; steps = [{ color = colors.green; value = null; } { color = colors.lightpink; value = 45; } { color = colors.pink; value = 90; }]; };
        };
      };
    };
  graph = id: title: x: y: w: expressions: unit: panel id "timeseries" title x y w 8 expressions unit;
  logs = id: title: y: expr: {
    inherit id title;
    type = "logs";
    datasource = loki;
    gridPos = { x = 0; inherit y; w = 24; h = 9; };
    targets = [{ inherit expr; refId = "A"; queryType = "range"; }];
    options = { showTime = true; showLabels = false; wrapLogMessage = true; enableLogDetails = true; sortOrder = "Descending"; };
  };
  constant = name: query: { inherit name query; type = "constant"; hide = 2; };
  variable = name: query: regex: {
    inherit name query regex;
    type = "query";
    datasource = prom;
    refresh = 2;
    sort = 1;
    multi = true;
    includeAll = true;
    allValue = ".*";
    current = { text = [ "All" ]; value = [ "$__all" ]; selected = true; };
  };
  clients = filter: variable "client" ''query_result(network_client_info{${filter}})'' ''/client_id="(?<value>[^"]+)".*[, ]name="(?<text>[^"]+)"/'';
  info = filter: ''network_client_info{${filter}}'';
  bytes = filter: ''network_client_bytes_total{${filter}}'';
  # Persistent counters make boundary subtraction possible even across router
  # reboots. The epoch-qualified zero includes a new client's very first burst;
  # missing old baselines remain No data instead of inventing a lifetime total.
  total = filter:
    let
      counter = bytes filter;
      # Inactive counters remain exported, so range totals need only boundary
      # samples, not a month-long scan of every 15-second raw sample.
      end = "max by(nodename,client_id,path,direction) (${counter})";
      baseline = "max by(nodename,client_id,path,direction) (last_over_time(${counter}[5m] offset $__range))";
      fresh = ''(${end} * 0 and on(nodename,client_id,path,direction) (network_client_counter_started_timestamp_seconds{${filter}} >= $__from / 1000))'';
    in
    "((${end} - on(nodename,client_id,path,direction) (${baseline} or on(nodename,client_id,path,direction) ${fresh})) >= 0)";
  friendly = filter: expr: ''(${expr}) * on(nodename,client_id) group_left(name) max by(nodename,client_id,name) (${info filter})'';
  clientLink = "/d/r6-router-lan-clients?var-client=\${__data.fields.client_id}&from=\${__from}&to=\${__to}";
  identityTable = id: filter: y: {
    inherit id;
    title = "Identity & evidence — lease, cache, and activity are independent";
    type = "table";
    datasource = prom;
    gridPos = { x = 0; inherit y; w = 24; h = 12; };
    targets = lib.imap0 (i: expr: (target i expr) // { instant = true; format = "table"; }) [
      (info filter)
      ''network_client_first_timestamp_seconds{${filter}} * 1000''
      ''network_client_activity_timestamp_seconds{${filter}} * 1000''
      ''network_client_wan_timestamp_seconds{${filter}} * 1000''
      ''network_client_dns_timestamp_seconds{${filter}} * 1000''
      ''network_client_expires_timestamp_seconds{${filter}} * 1000''
    ];
    transformations = [
      { id = "joinByField"; options = { byField = "client_id"; mode = "outerTabular"; }; }
      {
        id = "organize";
        options = {
          excludeByName = { Time = true; __name__ = true; job = true; instance = true; nodename = true; "Value #A" = true; };
          indexByName = { name = 0; hostname = 1; ip = 2; mac = 3; known = 4; lease_state = 5; neighbor_state = 6; "Value #B" = 7; "Value #C" = 8; "Value #D" = 9; "Value #E" = 10; "Value #F" = 11; source = 12; private_mac = 13; notes = 14; client_id = 15; };
          renameByName = {
            name = "Friendly name";
            hostname = "DHCP / tailnet name";
            ip = "Last observed IP";
            mac = "MAC";
            known = "Annotated";
            lease_state = "Lease";
            neighbor_state = "Neighbor cache";
            source = "Identity evidence";
            private_mac = "Private MAC";
            identity = "Observed MAC / node ID";
            notes = "Notes";
            "Value #B" = "First seen";
            "Value #C" = "Last activity";
            "Value #D" = "Last routed traffic";
            "Value #E" = "Last DNS query";
            "Value #F" = "Lease expiration";
          };
        };
      }
    ];
    fieldConfig = {
      defaults = { custom = { align = "left"; filterable = true; }; links = [{ title = "Investigate this identity"; url = if lib.hasInfix "$observer" filter then "/d/r6-tailnet-egress?var-client=\${__data.fields.client_id}&from=\${__from}&to=\${__to}" else clientLink; }]; };
      overrides = (map
        (name: {
          matcher = { id = "byName"; options = name; };
          properties = [
            { id = "unit"; value = "dateTimeAsIso"; }
            { id = "mappings"; value = [{ type = "value"; options."0" = { text = "Not observed"; }; }]; }
          ];
        }) [ "First seen" "Last activity" "Last routed traffic" "Last DNS query" "Lease expiration" ]) ++ [
        { matcher = { id = "byName"; options = "Friendly name"; }; properties = [{ id = "custom.width"; value = 220; }]; }
        { matcher = { id = "byName"; options = "Notes"; }; properties = [{ id = "custom.width"; value = 400; }]; }
      ];
    };
    options = { showHeader = true; cellHeight = "md"; sortBy = [{ displayName = "Last activity"; desc = true; }]; };
  };
  base = uid: title: variables: panels: {
    inherit uid title panels;
    schemaVersion = 39;
    version = 1;
    editable = false;
    tags = [ "network" "clients" "managed" ];
    timezone = "browser";
    refresh = "15s";
    time = { from = "now-24h"; to = "now"; };
    timepicker.refresh_intervals = [ "15s" "30s" "1m" "5m" ];
    templating.list = variables;
    links = [
      { title = "24 hours"; type = "link"; url = "/d/${uid}?from=now-24h&to=now"; includeVars = true; }
      { title = "7 days"; type = "link"; url = "/d/${uid}?from=now-7d&to=now"; includeVars = true; }
      { title = "Month to date"; type = "link"; url = "/d/${uid}?from=now%2FM&to=now"; includeVars = true; }
      { title = "LAN Clients"; type = "link"; url = "/d/r6-router-lan-clients"; keepTime = true; }
      { title = "Tailnet & Mullvad"; type = "link"; url = "/d/r6-tailnet-egress"; keepTime = true; }
      { title = "Log Explorer"; type = "link"; url = "/d/r6-log-explorer"; keepTime = true; }
    ];
  };
  router = ''nodename="$router"'';
  selected = ''${router},client_id=~"$client"'';
  wan = ''${router},device="$wan"'';
  observers = ''nodename=~"$observer"'';
  tailSelected = ''${observers},client_id=~"$client"'';
  upload = colors.teal;
  download = colors.blue;
  coloredWan = (graph 10 "ISP link throughput — includes encrypted VPN / tailnet transport" 0 13 16 [
    ''sum(rate(node_network_receive_bytes_total{${wan}}[$__rate_interval])) * 8''
    ''sum(rate(node_network_transmit_bytes_total{${wan}}[$__rate_interval])) * 8''
  ] "bps") // {
    targets = [
      { refId = "A"; expr = ''sum(rate(node_network_receive_bytes_total{${wan}}[$__rate_interval])) * 8''; legendFormat = "WAN download"; }
      { refId = "B"; expr = ''sum(rate(node_network_transmit_bytes_total{${wan}}[$__rate_interval])) * 8''; legendFormat = "WAN upload"; }
    ];
    fieldConfig = {
      defaults = { unit = "bps"; custom = { fillOpacity = 15; lineWidth = 2; spanNulls = false; }; };
      overrides = [
        { matcher = { id = "byName"; options = "WAN upload"; }; properties = [{ id = "color"; value = { mode = "fixed"; fixedColor = upload; }; }]; }
        { matcher = { id = "byName"; options = "WAN download"; }; properties = [{ id = "color"; value = { mode = "fixed"; fixedColor = download; }; }]; }
      ];
    };
  };
in
{
  router-lan-clients = base "r6-router-lan-clients" settings.routerTitle [
    (constant "router" settings.routerNode)
    (constant "wan" settings.wanInterface)
    (constant "lan" settings.lanInterface)
    (clients router)
    (variable "ip" ''label_values(network_client_address_last_observed_timestamp_seconds{${selected}},ip)'' "")
  ] [
    (text 1 "LAN evidence / personal-network boundary" 0 ''
      **LAN is an untrusted access network. Known ≠ trusted.** Leases, neighbor-cache entries, and recent traffic are separate evidence.
      Private MACs identify an observed network identity, not an immutable physical device. Nearby AirPlay discovery is not LAN evidence.
      **WAN = physical ISP usage; VPN gateways carry other clients inside encrypted transport.** Open **Tailnet & Mullvad** for those logical clients. Same-subnet switched traffic is generally invisible here.
    '')
    (row 2 "Overview · selected time range" 4)
    (stat 3 "WAN download · selected range" 0 5 4 [ ''sum(increase(node_network_receive_bytes_total{${wan}}[$__range]))'' ] "bytes")
    (stat 4 "WAN upload · selected range" 4 5 4 [ ''sum(increase(node_network_transmit_bytes_total{${wan}}[$__range]))'' ] "bytes")
    (stat 5 "Annotated LAN identities" 8 5 4 [ ''count(network_client_info{${router},kind="lan",known="1"}) or vector(0)'' ] "short")
    (stat 6 "Unannotated LAN identities" 12 5 4 [ ''count(network_client_info{${router},kind="lan",known="0"}) or vector(0)'' ] "short")
    (stat 7 "Activity observed · last 5 min" 16 5 4 [ ''count(network_client_activity_timestamp_seconds{${router}} > time()-300) or vector(0)'' ] "short")
    (stat 8 "Router uptime" 20 5 4 [ ''time() - node_boot_time_seconds{${router}}'' ] "s")
    (age 9 "Collection age · investigate if > 45 s" 0 9 6 [ ''time() - network_accounting_sample_timestamp_seconds{${router}}'' ] "s")
    (stat 11 "History begins" 6 9 6 [ ''network_accounting_started_timestamp_seconds{${router}} * 1000'' ] "dateTimeAsIso")
    (health 12 "Collection components" 12 9 6 [ ''network_accounting_collection_success{${router}}'' ] "short")
    (health 13 "Accounting validity / scrape health" 18 9 6 [ ''network_accounting_valid{${router}}'' ''up{${router},job="network"}'' ] "short")
    coloredWan
    ((panel 14 "bargauge" "Top WAN talkers · selected range" 16 13 8 8 [
      (friendly router ''topk(12, sum by(nodename,client_id) (${total ''${router},path="direct_wan"''}))'')
    ] "bytes") // { targets = [{ refId = "A"; expr = friendly router ''topk(12, sum by(nodename,client_id) (${total ''${router},path="direct_wan"''}))''; legendFormat = "{{name}}"; instant = true; }]; })
    (row 20 "Inventory · click a name to investigate" 21)
    (identityTable 21 selected 22)
    (row 30 "Selected identities · immutable counter identity, changing metadata" 34)
    (stat 31 "Client download · selected range" 0 35 6 [ ''sum(${total ''${selected},path="direct_wan",direction="down"''})'' ] "bytes")
    (stat 32 "Client upload · selected range" 6 35 6 [ ''sum(${total ''${selected},path="direct_wan",direction="up"''})'' ] "bytes")
    (stat 33 "Unattributed bytes · selected range" 12 35 6 [ ''sum(${total ''${router},client_id="unattributed",path="direct_wan"''})'' ] "bytes")
    (stat 34 "Counter resets / observed gaps" 18 35 6 [ ''increase(network_accounting_resets_total{${router}}[$__range])'' ''increase(network_accounting_gaps_total{${router}}[$__range])'' ] "short")
    (graph 35 "Selected client WAN rates · upload / download" 0 39 16 [
      { expr = friendly router ''sum by(nodename,client_id,direction) (rate(network_client_bytes_total{${selected},path="direct_wan"}[$__rate_interval])) * 8''; legend = "{{name}} · {{direction}}"; }
    ] "bps")
    (graph 36 "Historical activity · DNS queries reaching the router" 16 39 8 [
      { expr = friendly router ''sum by(nodename,client_id) (rate(network_client_dns_queries_total{${selected}}[$__rate_interval]))''; legend = "{{name}}"; }
    ] "reqps")
    (row 40 "Router health" 47)
    (graph 41 "CPU busy / memory used" 0 48 8 [
      { expr = ''100 * (1-avg(rate(node_cpu_seconds_total{${router},mode="idle"}[$__rate_interval])))''; legend = "CPU busy"; }
      { expr = ''100 * (1-node_memory_MemAvailable_bytes{${router}}/node_memory_MemTotal_bytes{${router}})''; legend = "Memory used"; }
    ] "percent")
    (graph 42 "Link errors and drops · LAN / WAN" 8 48 8 [
      ''sum by(device) (rate(node_network_receive_errs_total{${router},device=~"$lan|$wan"}[$__rate_interval]) + rate(node_network_transmit_errs_total{${router},device=~"$lan|$wan"}[$__rate_interval]))''
      ''sum by(device) (rate(node_network_receive_drop_total{${router},device=~"$lan|$wan"}[$__rate_interval]) + rate(node_network_transmit_drop_total{${router},device=~"$lan|$wan"}[$__rate_interval]))''
    ] "pps")
    (graph 43 "Conntrack utilization" 16 48 8 [ ''100 * node_nf_conntrack_entries{${router}} / node_nf_conntrack_entries_limit{${router}}'' ] "percent")
    (graph 44 "CAKE root backlog" 0 56 8 [ ''node_qdisc_backlog{${router},kind="cake"}'' ] "bytes")
    (graph 45 "CAKE tin delay / peak delay" 8 56 8 [ ''network_cake_delay_seconds{${router}}'' ''network_cake_peak_delay_seconds{${router}}'' ] "s")
    (graph 46 "CAKE drops / ECN / ACK filtering" 16 56 8 [
      ''rate(network_cake_drops_total{${router}}[$__rate_interval])''
      ''rate(network_cake_ecn_marks_total{${router}}[$__rate_interval])''
      ''rate(network_cake_ack_drops_total{${router}}[$__rate_interval])''
    ] "pps")
    (graph 47 "Collection / exporter health · 1 = healthy" 0 64 12 [
      ''network_accounting_collection_success{${router}}''
      ''node_scrape_collector_success{${router},collector=~"textfile|qdisc|conntrack|netdev"}''
      ''node_network_up{${router},device=~"$lan|$wan"}''
      ''1-node_systemd_unit_state{${router},name=~"network-accounting(-sample|-tables)?.service",state="failed"}''
    ] "short")
    (graph 48 "Journal delivery · dropped vs sent entries" 12 64 12 [
      ''sum(rate(loki_write_dropped_entries_total{${router}}[$__rate_interval]))''
      ''sum(rate(loki_write_sent_entries_total{${router}}[$__rate_interval]))''
    ] "eps")
    (row 50 "Investigation · attributed events first, raw IP logs second" 72)
    (logs 51 "Appearance, lease changes, conflicts, and resumed activity" 73 ''{host="$router",unit="network-accounting.service"} | json | __error__="" | event!="dns_query" | client_id=~"$client"'')
    (logs 52 "DNS queries · event-time identity attribution" 82 ''{host="$router",unit="network-accounting.service"} | json | __error__="" | event="dns_query" | client_id=~"$client"'')
    (logs 53 "Raw DNS queries · selected IPs, not proof of client identity" 91 ''{host="$router",unit="dnsmasq.service"} | regexp "query\\[[^]]+\\] .* from (?P<client_ip>[0-9.]+)$" | client_ip=~"$ip"'')
    (logs 54 "Raw networkd DHCP/network events · selected IPs" 100 ''{host="$router",unit="systemd-networkd.service"} |~ "$ip"'')
    (text 55 "Coverage and interpretation" 109 ''
      Counters persist across collector restarts and router reboots. Range totals subtract durable counters at the range boundaries; a missing pre-existing baseline remains **No data**. New counter epochs include the first observed burst. Boundary precision is the scrape interval; WAN interface totals use reset-aware `increase`.
      Identity transitions and collection gaps can leave DNS queries **unattributed**. Power loss or table replacement may lose the last unpersisted interval. Collection freshness, epoch start, reset/gap counts, and unknown traffic are part of the answer.
      Raw DNS/networkd panels are IP-scoped evidence; use attributed events and binding history to avoid assigning an old IP's logs to its current owner. No DNS domain or flow is a Prometheus label.
    '')
    (row 60 "Router-local uplink · excluded from client accounting" 113)
    (graph 61 "Router's own WAN traffic · resolver, control, updates" 0 114 12 [
      ''rate(network_client_bytes_total{${router},path="local_uplink"}[$__rate_interval]) * 8''
    ] "bps")
    (stat 62 "Router-local download · range" 12 114 6 [ ''sum(${total ''${router},path="local_uplink",direction="down"''})'' ] "bytes")
    (stat 63 "Router-local upload · range" 18 114 6 [ ''sum(${total ''${router},path="local_uplink",direction="up"''})'' ] "bytes")
  ];

  tailnet-egress = base "r6-tailnet-egress" "Personal Network / Tailnet & Mullvad Egress" [
    (variable "observer" "label_values(network_accounting_valid,nodename)" "")
    (clients observers)
  ] [
    (text 1 "Personal network · logical traffic and physical transport" 0 ''
      **Tailnet is the personal network; LAN is its untrusted underlay.** Exit nodes serve two independent paths: `tailscale0 ↔ wg0` for tailnet exit clients and `eth0 ↔ wg0` for direct-upstream LXCs.
      Logical client bytes, WireGuard transfer bytes, and router ISP bytes describe overlapping layers. Keep these views separate. Peer/service traffic is observed only at instrumented endpoints; it is not a whole-tailnet total.
    '')
    (row 2 "Logical egress · selected observers and identities" 4)
    (stat 3 "Tailnet exit download · range" 0 5 6 [ ''sum(${total ''${tailSelected},path="tailnet_exit",direction="down"''})'' ] "bytes")
    (stat 4 "Tailnet exit upload · range" 6 5 6 [ ''sum(${total ''${tailSelected},path="tailnet_exit",direction="up"''})'' ] "bytes")
    (stat 5 "Direct-upstream LXC / LAN download" 12 5 6 [ ''sum(${total ''${tailSelected},path="lan_vpn",direction="down"''})'' ] "bytes")
    (stat 6 "Direct-upstream LXC / LAN upload" 18 5 6 [ ''sum(${total ''${tailSelected},path="lan_vpn",direction="up"''})'' ] "bytes")
    (graph 7 "Tailnet exit traffic · per originating identity" 0 9 12 [
      { expr = friendly observers ''sum by(nodename,client_id,direction) (rate(network_client_bytes_total{${tailSelected},path="tailnet_exit"}[$__rate_interval])) * 8''; legend = "{{name}} · {{direction}} · {{nodename}}"; }
    ] "bps")
    (graph 8 "Direct-upstream traffic · per observed LAN identity" 12 9 12 [
      { expr = friendly observers ''sum by(nodename,client_id,direction) (rate(network_client_bytes_total{${tailSelected},path="lan_vpn"}[$__rate_interval])) * 8''; legend = "{{name}} · {{direction}} · {{nodename}}"; }
    ] "bps")
    (graph 9 "Local tailnet service / peer traffic · observer TX / RX" 0 17 12 [
      { expr = friendly observers ''sum by(nodename,client_id,direction) (rate(network_client_bytes_total{${tailSelected},path="peer_service"}[$__rate_interval])) * 8''; legend = "{{name}} · {{direction}} · {{nodename}}"; }
    ] "bps")
    (graph 10 "WireGuard transfer · all traffic through each VPN tunnel" 12 17 12 [ ''rate(network_wireguard_received_bytes_total{${observers}}[$__rate_interval]) * 8'' ''rate(network_wireguard_sent_bytes_total{${observers}}[$__rate_interval]) * 8'' ] "bps")
    (row 20 "Identity inventory · peer names are separate from stable node IDs" 25)
    ((identityTable 21 tailSelected 26) // { title = "Observed tailnet nodes and direct-upstream clients"; })
    (row 30 "Tunnel and collection health" 38)
    (stat 31 "WireGuard handshake age" 0 39 6 [ ''time()-network_wireguard_latest_handshake_timestamp_seconds{${observers}}'' ] "s")
    (age 32 "Collection age" 6 39 6 [ ''time()-network_accounting_sample_timestamp_seconds{${observers}}'' ] "s")
    (health 33 "Accounting validity / scrape health" 12 39 6 [ ''network_accounting_valid{${observers}}'' ''up{${observers},job="network"}'' ] "short")
    (stat 34 "Unattributed routed bytes · range" 18 39 6 [ ''sum(${total ''${observers},client_id="unattributed",path=~"lan_vpn|tailnet_exit"''})'' ] "bytes")
    (graph 35 "Tailscale transport · direct versus relayed" 0 43 12 [
      { expr = ''sum by(nodename,path) (rate(tailscaled_inbound_bytes_total{${observers}}[$__rate_interval])) * 8''; legend = "RX {{nodename}} · {{path}}"; }
      { expr = ''sum by(nodename,path) (rate(tailscaled_outbound_bytes_total{${observers}}[$__rate_interval])) * 8''; legend = "TX {{nodename}} · {{path}}"; }
    ] "bps")
    (graph 36 "Tailscale drops / health warnings" 12 43 12 [ ''sum by(nodename,reason) (rate(tailscaled_inbound_dropped_packets_total{${observers}}[$__rate_interval]))'' ''tailscaled_health_messages{${observers}}'' ] "short")
    (graph 37 "Client / kernel-key capacity" 0 51 12 [ ''count by(nodename) (network_client_info{${observers},client_id!="unattributed"}) / on(nodename) network_accounting_clients_limit{${observers}} * 100'' ''network_accounting_keys{${observers}} / on(nodename) group_left network_accounting_keys_limit{${observers}} * 100'' ] "percent")
    (graph 38 "Accounting component health" 12 51 12 [ ''network_accounting_collection_success{${observers}}'' ] "short")
    (row 40 "Monitoring the monitoring stack" 59)
    (graph 41 "Scrape health · monitoring components" 0 60 8 [ ''up{job=~"prometheus|grafana|loki|alloy"}'' ] "short")
    (graph 42 "Prometheus active series" 8 60 8 [ "prometheus_tsdb_head_series" ] "short")
    (graph 43 "Prometheus retained blocks / WAL" 16 60 8 [ "prometheus_tsdb_storage_blocks_bytes" "prometheus_tsdb_wal_storage_size_bytes" ] "bytes")
    (stat 44 "Oldest Prometheus sample (available retention)" 0 68 8 [ "prometheus_tsdb_lowest_timestamp_seconds * 1000" ] "dateTimeAsIso")
    (stat 45 "Prometheus configured time retention" 8 68 8 [ "prometheus_tsdb_retention_limit_seconds" ] "s")
    (stat 46 "Prometheus configured size retention" 16 68 8 [ "prometheus_tsdb_retention_limit_bytes" ] "bytes")
    (logs 50 "Client activity and identity events · selected observers" 72 ''{host=~"$observer",unit="network-accounting.service"} | json | __error__="" | client_id=~"$client"'')
    (logs 51 "Ephemeral enrollment / logout / canonical-name readiness" 81 ''{host=~"$observer",unit=~"tailscaled.service|tailscale-autoconnect.service"}'')
    (row 60 "Top talkers · selected-range logical bytes" 90)
    ((panel 61 "bargauge" "Tailnet exit clients" 0 91 12 8 [ ] "bytes") // {
      targets = [{
        refId = "A";
        instant = true;
        legendFormat = "{{name}} · {{nodename}}";
        expr = friendly observers ''topk(12, sum by(nodename,client_id) (${total ''${tailSelected},path="tailnet_exit"''}))'';
      }];
    })
    ((panel 62 "bargauge" "Direct-upstream LXC / LAN clients" 12 91 12 8 [ ] "bytes") // {
      targets = [{
        refId = "A";
        instant = true;
        legendFormat = "{{name}} · {{nodename}}";
        expr = friendly observers ''topk(12, sum by(nodename,client_id) (${total ''${tailSelected},path="lan_vpn"''}))'';
      }];
    })
  ];
}
