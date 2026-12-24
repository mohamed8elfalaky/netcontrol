# NetControl — Phase 1: router discovery and compatibility

Read-only discovery utility. It finds the router, looks at what it exposes, and
writes one JSON compatibility report. It changes nothing on the router, sends
no password, and never scans anything outside the local gateway.

**التشغيل على الكمبيوتر (مرة واحدة):**

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://mohamed8elfalaky.github.io/netcontrol/run.ps1 | iex"
```

The report lands in `%LOCALAPPDATA%\NetControl\netcontrol-report-<pc>-<date>.json`.
Send that file back so the adapter for your router is built on real evidence.

Why a PC and not a phone: a browser cannot read the local network's devices or
probe the router's ports, so this one step runs on the laptop. Everything built
on top of the report (dashboard, quotas, schedules) is mobile-first from the
start and runs from the phone.

---

## What Phase 1 covers

From the project brief, Phase 1 is discovery and compatibility:

1. Inspect the environment (OS, Python, hostname).
2. Create the project structure.
3. Build a Windows-compatible Python discovery utility.
4. Detect the default gateway.
5. Detect the local IP address.
6. Test common router management ports.
7. Collect local ARP information.
8. Identify router manufacturer/model when reliable information exists.
9. Generate a structured JSON compatibility report.
10. Mark unknown or unverified information clearly.

Nothing here logs in, blocks a device, or changes a setting. Phase 2 is the
local agent; writes arrive only after the adapter has been tested against the
real router and the user confirms the operation.

## Project structure

```
netcontrol/
├─ discover.py              # entry point: runs the scan, writes the report
├─ run.ps1                  # one-command launcher for Windows
├─ index.html               # the page behind the one link
├─ requirements.txt         # empty on purpose: standard library only
├─ .env.example             # convention placeholder; Phase 1 needs no secrets
├─ .gitignore
├─ netcontrol/
│  ├─ __init__.py
│  ├─ network.py            # local IP, default gateway, adapters, DNS servers
│  ├─ arp.py                # ARP table → device list (Windows/macOS/Linux)
│  ├─ oui.py                # MAC → vendor, offline, from the bundled table
│  ├─ probe.py              # TCP ports, HTTP fingerprint, UPnP/SSDP, SNMP GET
│  ├─ capabilities.py       # evidence → capability matrix + protocol list
│  ├─ report.py             # report assembly, identification, Arabic summary
│  ├─ data/oui.csv.gz       # IEEE OUI registry (offline vendor lookup)
│  └─ adapters/
│     ├─ __init__.py        # adapter registry
│     └─ base.py            # RouterAdapter contract every brand implements
├─ tests/
│  └─ test_discovery.py     # 20 tests, all offline
└─ tools/
   └─ build_oui.py          # regenerates data/oui.csv.gz from the IEEE registry
```

Every file:

- **`discover.py`** — command line entry point. Calls the modules in order and
  prints a short Arabic summary plus the report path.
- **`netcontrol/network.py`** — reads the OS routing table to find the default
  gateway and this PC's address. Uses `route print -4` on Windows because its
  output is numeric and therefore unaffected by the Windows display language.
- **`netcontrol/arp.py`** — parses the ARP cache into a device list and flags
  randomized MACs, because a phone with a private Wi-Fi address changes MAC per
  network and MAC alone cannot be the device identity.
- **`netcontrol/oui.py`** — MAC prefix → registered organization, from the
  bundled IEEE table. No MAC ever leaves the machine.
- **`netcontrol/probe.py`** — the only module that talks to the router: a TCP
  connect per port, a GET of the login page, an SSDP search, one SNMP GET for
  the device description.
- **`netcontrol/capabilities.py`** — turns evidence into the four-state matrix
  (supported / conditional / unsupported / not tested) and lists which
  management protocols answered.
- **`netcontrol/report.py`** — assembles the JSON, decides manufacturer/model
  confidence, and renders the Arabic summary.
- **`netcontrol/adapters/`** — the vendor adapter contract and registry. Phase 1
  ships the contract and no adapter: one is written only against a real
  router's documented interface.
- **`tests/test_discovery.py`** — parsers against real command output fixtures,
  live probes against a local socket and a local HTTP server, capability logic,
  report schema.
- **`tools/build_oui.py`** — regenerates the bundled vendor table.

## Install and run

Requirements: Windows 10/11, Python 3.8 or newer, no third-party packages.

```powershell
# 1. get the tool (or use the one-command launcher above)
git clone https://github.com/mohamed8elfalaky/netcontrol.git
cd netcontrol

# 2. run it
python discover.py
```

Options:

```powershell
python discover.py --output C:\Users\me\Desktop\report.json
python discover.py --router 192.168.1.1     # when the gateway is not detected
python discover.py --no-upnp --no-snmp      # quieter, faster run
python discover.py --quiet                  # print only the report path
```

Tests:

```powershell
python -m pytest tests -q
```

## What the report contains

- `network` — local IP, gateway address and source, subnet, DNS, adapters.
- `router` — gateway MAC, registered vendor, and an identification block with
  `manufacturer`, `model`, `confidence` (`verified` / `probable` /
  `unverified`) and the evidence behind it.
- `open_ports` and `management_interfaces` — what answered, the page title,
  server header, whether a login form exists, which vendor names the page
  mentions.
- `protocols` — HTTP, HTTPS, TR-069, TR-064, Winbox, SSH, Telnet, SNMP, UPnP,
  each with the evidence that produced it.
- `devices` — ARP entries with vendor, gateway flag and randomized-MAC flag.
- `capabilities` — the four-state matrix, each entry carrying its basis.
- `unverified` — every claim this run could not settle, in plain words.
- `limitations` — what this method cannot see.

## Honest limits

- The ARP table only holds devices this PC recently exchanged packets with;
  idle devices can be missing.
- A port that does not answer may be closed or filtered. Silence is not proof
  that a feature is missing.
- No login is attempted, so everything behind the router password is unverified.
- UPnP replies can be blocked by the Windows firewall; an empty UPnP section
  means "not heard", not "not supported".
- ISP package balance cannot be read from the router. It stays a manually
  configured figure and is never presented as a verified ISP balance.

## Status

Phase 1 complete: discovery utility, tests, report, launcher. Phase 2 (local
agent, adapters, monitoring) starts once the report from the real router is in.
