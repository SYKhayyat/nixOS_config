# packages/blocklists.nix
#
# The upstream DNS blocklists behind modules/system/network.nix: adult sites and
# a threat-intel set of malware, phishing and C2 domains, published by Hagezi
# (https://github.com/hagezi/dns-blocklists) and consumed in the `dnsmasq/`
# form — one `local=/domain/` line per name, which dnsmasq answers with
# NXDOMAIN for that name *and every subdomain of it*.
#
# That last word is the whole reason this file takes the `dnsmasq/` variant and
# not the `hosts/` one. A hosts-format block only kills the names it spells out,
# and Hagezi spells them out without the `www.` — measured against this very
# list, `pornhub.com` was blocked and `www.pornhub.com` resolved to the real
# site. `local=/pornhub.com/` kills both, plus every cdn a blocked page embeds.
#
# This file is a pin and a swap-file, not a policy. Which lists are on, and why
# an entry is here at all, is network.nix's business.
#
# ── The pins ──────────────────────────────────────────────────────────────
#
# A pin is the SHA-256 of the list's contents, so what the machine blocks is a
# fact recorded in git rather than whatever the network happened to serve on
# the day of the build. `just switch` / `test` / `build` move the pins before
# they rebuild (tools/bump-blocklists.py; `just update-blocklists` alone does
# just the move), because a pure flake cannot name a moving target at eval
# time.
#
# Nothing below the `hashes` attrset is machine-written, and nothing IN it is
# meant to be edited by hand: run the tool, which rewrites the hashes and
# reports what moved.
{ pkgs }:

let
  base = "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/dnsmasq/";

  # Keyed by the file name under `dnsmasq/` above: `pro` is `dnsmasq/pro.txt`.
  hashes = {
    "pro" = "sha256-9fq+DF/W30uwYa4rsBEmFtTscot9LV3Qj7sK0R5NxRM=";
    "tif.medium" = "sha256-rLXqBmFzXYGK62vz4LoONNGDeRVLSq1BmrocrheVm1k=";
    "nsfw" = "sha256-ZlECiwv3tjRKVBchL39MhqJWGKt2XxaJQwB3YU5+mZU=";
    "social" = "sha256-Yrt+ceNeqzV+zxtP/CSSLgQkswNkJWwasPr6hhtmgzg=";
    "doh-vpn-proxy-bypass" = "sha256-hnvj4+IuMlNmDrZfh6ozaBfwnS9GHpixw6x28WPtvww=";
    "nosafesearch" = "sha256-xczzBuc5fyZOKobp1zo5FzclAyBeXSLX4/agIG3nR0s=";
    "libredirect" = "sha256-T9bd0uOyLXtw4VoZmzEciDQDS1Ytlm/8Nl2Z/q7Oxx4=";
  };

  fetch =
    file:
    pkgs.fetchurl {
      name = "hagezi-${file}.txt";
      url = "${base}${file}.txt";
      hash = hashes.${file};
    };

  # ── Which lists, and what each one is for ───────────────────────────────
  #
  # `pro`        Multi PRO: malware, phishing, scam and fake-shop domains, plus
  #              ad/tracker infrastructure. The general-purpose fence.
  # `tif.medium` Threat-intelligence feeds (abuse.ch-style): botnet C2, malware
  #              delivery, phishing hosts. The medium tier and not the full one
  #              on purpose — full is 821k names against medium's 259k, for a
  #              laptop that is already covered by the other two lists.
  # `nsfw`       Adult: aggregates the major adult blocklists.
  #
  # `social`     Social networks, the fediverse (every Mastodon/Lemmy instance it
  #              knows), and the Redlib and Nitter front-ends.
  # `doh-vpn-proxy-bypass`
  #              The ways around a DNS block: DoH resolvers, VPN providers, Tor,
  #              web proxies. Also blocks tailscale.com and ngrok — see `allowed`.
  # `nosafesearch`
  #              Search engines that cannot be held to SafeSearch.
  #
  # Deliberately NOT here: `ultimate` (also piracy, spam TLDs, smart-TV
  # telemetry — wider than asked for) and `gambling`.
  sources = [
    (fetch "pro")
    (fetch "tif.medium")
    (fetch "nsfw")
    (fetch "social")
    (fetch "doh-vpn-proxy-bypass")
    (fetch "nosafesearch")
  ];

  # Names an upstream list blocks and this machine keeps, as an ERE matched
  # against the whole name or a parent of it. LinkedIn is in `social`, and is
  # kept for the reason given in network.nix.
  allowed = "linkedin\\.[a-z.]+|licdn\\.(com|cn)|lnkd\\.in";

  # ── Front-ends ──────────────────────────────────────────────────────────
  #
  # A front-end is somebody's server that shows a blocked site under its own
  # name, so blocking the site does nothing to it. LibRedirect (the browser
  # extension that sends people to them) publishes the live instances, which
  # makes its data the best list of what to close. Only front-ends for blocked
  # sites are taken, plus the metasearch engines, which proxy images from
  # everywhere with SafeSearch off. The YouTube, Wikipedia and StackOverflow
  # ones are left alone.
  libredirect = pkgs.fetchurl {
    name = "libredirect-instances.json";
    url = "https://raw.githubusercontent.com/libredirect/instances/main/data.json";
    hash = hashes.libredirect;
  };

  frontends = [
    "redlib"
    "nitter"
    "shitter"
    "proxiTok"
    "kittygram"
    "proxigram"
    "priviblur" # Tumblr
    "binternet" # Pinterest
    "painterest"
    "quetre" # Quora
    "rimgo" # Imgur
    "safetwitch"
    "twineo" # Twitch
    "neuters" # Reuters
    "skunkyArt" # DeviantArt
    "pixivFe"
    "vixipy"
    "phantom"
    "koub"
    "mezzo" # Tenor
    "gelbooru-go"
    "booruview"
    "searxng"
    "whoogle"
    "librey"
    "degoog"
    "4get"
  ];
in
{
  inherit sources;

  # One dnsmasq config fragment for all of them: de-duplicated (the lists overlap
  # heavily), with a header saying what it is, and parsed by dnsmasq itself as
  # part of the build — so a list that ever ships a line dnsmasq cannot read
  # fails here, in a build, and not at the next boot with no DNS.
  #
  # 836,392 unique names and ~72 MB of dnsmasq RSS, as measured on this machine
  # (2.93) on 2026-12-21. The cost is that one-time index, not
  # per-query: dnsmasq hashes the list once, so a blocked name answers as fast
  # as any other.
  conf = pkgs.runCommand "dnsmasq-blocklist.conf" { } ''
    # `// empty`: LibRedirect may drop a front-end, and that is not an error.
    # Losing nearly all of them is — it means the file changed shape.
    ${pkgs.jq}/bin/jq -r --argjson want '${builtins.toJSON frontends}' \
      '.[$want[]].clearnet // empty | .[]' ${libredirect} \
      | sed -E 's|^[a-z]+://||; s|[/:?#].*$||' \
      | grep -E '^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$' \
      | sed 's|.*|local=/&/|' > frontends
    [ "$(wc -l < frontends)" -ge 50 ] || {
      echo "only $(wc -l < frontends) front-ends found in LibRedirect's data" >&2
      exit 1
    }

    grep -h '^local=/' ${builtins.concatStringsSep " " (map toString sources)} frontends \
      | grep -vE '^local=/([^/]+\.)?(${allowed})/' \
      | sort -u > entries

    {
      echo '# Generated by packages/blocklists.nix — do not edit.'
      echo '# Hagezi lists + LibRedirect front-ends, pinned by content hash there.'
      echo "# $(wc -l < entries) names; each answers NXDOMAIN for itself and its subdomains."
      cat entries
    } > $out

    ${pkgs.dnsmasq}/bin/dnsmasq --test --conf-file=$out
  '';
}
