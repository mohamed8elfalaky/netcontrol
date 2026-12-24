#!/usr/bin/env python3
"""NetControl Phase 1 — read-only router discovery and compatibility report.

Finds the default gateway and this PC's address, probes the common management
ports, reads the local ARP table, fingerprints whatever answers, and writes a
JSON compatibility report. It changes nothing on the router, sends no
credentials and scans no address outside the local gateway.

    python discover.py
    python discover.py --router 192.168.1.1 --output report.json
"""

from __future__ import annotations

import argparse
import socket
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, Optional

from netcontrol import __version__, arp, network, oui, probe, report as report_builder


def _prepare_stdout() -> None:
    """Make Arabic and accented text printable on a Windows console."""
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8", errors="replace")  # type: ignore[attr-defined]
        except (AttributeError, ValueError):
            pass


def default_output_path(hostname: Optional[str] = None) -> Path:
    """``netcontrol-report-<host>-<date>.json`` next to the script's folder."""
    stamp = datetime.now().strftime("%Y%m%d-%H%M")
    name = (hostname or socket.gethostname() or "pc").replace(" ", "-")
    return Path.cwd() / f"netcontrol-report-{name}-{stamp}.json"


def discover(
    router_address: Optional[str] = None,
    port_timeout: float = 0.8,
    do_upnp: bool = True,
    do_snmp: bool = True,
    log=None,
) -> Dict[str, Any]:
    """Run the whole discovery and return the report dictionary."""
    def say(message: str) -> None:
        if log:
            log(message)

    started_at = datetime.now(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")

    say("reading local address and default gateway")
    local_ip = network.local_ip()
    gateway = network.default_gateway()
    target = router_address or gateway.get("address")
    dns = network.dns_servers()
    interfaces = network.interfaces()

    say("reading the ARP table")
    devices = arp.read_arp_table()
    gateway_mac = arp.mark_gateway(devices, target)
    gateway_vendor = oui.vendor_for_mac(gateway_mac) if gateway_mac else None

    ports: list = []
    management_interfaces: list = []
    snmp_descr: Optional[str] = None
    if target:
        say(f"probing management ports on {target}")
        ports = probe.scan_ports(target, timeout=port_timeout)
        say("reading the management page")
        management_interfaces = probe.fingerprint_http(target, ports)
        if do_snmp:
            say("asking the router for its SNMP description")
            snmp_descr = probe.snmp_get(target)

    upnp: list = []
    if do_upnp:
        say("asking the network for UPnP devices")
        upnp = probe.ssdp_discover()

    return report_builder.build_report(
        local_ip=local_ip,
        gateway=gateway,
        gateway_mac=gateway_mac,
        gateway_vendor=gateway_vendor,
        dns=dns,
        interfaces=interfaces,
        ports=ports,
        management_interfaces=management_interfaces,
        upnp=upnp,
        snmp_descr=snmp_descr,
        devices=devices,
        started_at=started_at,
    )


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="discover.py",
        description="NetControl Phase 1: read-only router discovery and compatibility report.",
    )
    parser.add_argument("--output", "-o", help="where to write the JSON report")
    parser.add_argument("--router", help="probe this address instead of the detected gateway")
    parser.add_argument("--timeout", type=float, default=0.8, help="per-port TCP timeout in seconds (default 0.8)")
    parser.add_argument("--no-upnp", action="store_true", help="skip UPnP/SSDP discovery")
    parser.add_argument("--no-snmp", action="store_true", help="skip the SNMP GET")
    parser.add_argument("--quiet", action="store_true", help="only print the report path")
    parser.add_argument("--version", action="version", version=f"NetControl discovery {__version__}")
    return parser


def main(argv: Optional[list] = None) -> int:
    _prepare_stdout()
    args = build_parser().parse_args(argv)

    def log(message: str) -> None:
        if not args.quiet:
            print(f"  · {message}", flush=True)

    print("NetControl — فحص الراوتر (قراءة فقط)", flush=True)
    try:
        data = discover(
            router_address=args.router,
            port_timeout=args.timeout,
            do_upnp=not args.no_upnp,
            do_snmp=not args.no_snmp,
            log=log,
        )
    except KeyboardInterrupt:
        print("stopped by user", file=sys.stderr)
        return 130

    output = Path(args.output) if args.output else default_output_path()
    written = report_builder.write_report(data, output)

    if not args.quiet:
        print()
        for line in report_builder.summary_ar(data):
            print(line)
        print()
        identification = data["router"]["identification"]
        print(f"Report written to: {written}")
        print(f"router={data['router']['address']} manufacturer={identification['manufacturer']} "
              f"model={identification['model']} confidence={identification['confidence']}")
    else:
        print(str(written))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
