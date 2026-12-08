# modules/system/network.nix
#
# NetworkManager, DNS, the firewall, sshd — one feature, one file, so `focus`
# can decline the whole stack by not importing it.
{ pkgs, ... }:

let
  # ── Distraction block, enforced at DNS ───────────────────────────────────
  #
  # DNS cannot filter a URL path, only names, so this is the set of whole sites
  # to make vanish; YouTube Shorts is a browser filter (toolkit.nix) because it
  # shares a name with the YouTube you keep. An entry is the apex domain; the
  # `address` form below (`/.domain/`) blocks the apex AND every subdomain —
  # `www.reddit.com`, `old.reddit.com`, `m.reddit.com` with one line — and with
  # no IP after it dnsmasq answers NXDOMAIN, so the browser fails instantly as
  # if the site did not exist (no connection attempt, no captive-portal spin).
  #
  # Deliberately NOT here: youtube.com / youtu.be / music.youtube.com / the
  # Google CDNs YouTube needs (googlevideo, ytimg, gstatic, googleapis) — that
  # is the one video site kept; and LinkedIn, Substack, Medium — the "aggressive"
  # fence stops at distraction, not at anything you might actually use.
  #
  # ── The list below is one of the block's two halves ─────────────────────
  #
  # It is the half a person writes: sites you can name, each with the reason it
  # is here. The other half is 555,000 adult and malware domains that nobody
  # can name, fetched from Hagezi's published lists and pinned in
  # ../../packages/blocklists.nix — see `conf-file` below. Curation is why both
  # exist: the upstream lists catch what you would stumble onto, this list
  # catches what you would type.
  #
  # Adult sites appear in both on purpose. The upstream NSFW list covers the
  # long tail; the entries below are the mainstream ones, so that the answer to
  # "is it blocked?" is a `grep` in this file rather than a 100k-line upstream
  # list — and so a site the list happens to miss can be closed here in one line
  # (spankbang.porn was exactly that: its mirror was covered, the domain was
  # not).
  blockedSites = [
    # Reddit — the one that started all this
    "reddit.com"

    # Social (LinkedIn kept on purpose — jobs/networking)
    "twitter.com"
    "x.com"
    "t.co"
    "instagram.com"
    "facebook.com"
    "tiktok.com"
    "threads.net"
    "bsky.app"

    # News — all of it, not just front pages
    "cnn.com"
    "foxnews.com"
    "nytimes.com"
    "washingtonpost.com"
    "wsj.com"
    "bbc.com"
    "bbc.co.uk"
    "nbcnews.com"
    "cbsnews.com"
    "go.com" # Disney/ABC (also espn.go.com)
    "usatoday.com"
    "nypost.com"
    "huffpost.com"
    "dailymail.co.uk"
    "theguardian.com"
    "reuters.com"
    "apnews.com"
    "politico.com"
    "axios.com"
    "npr.org"
    "bloomberg.com"
    "forbes.com"
    "businessinsider.com"
    "drudgereport.com"
    "vox.com"
    "theverge.com"
    "techcrunch.com"
    "arstechnica.com"
    "wired.com"
    "engadget.com"
    "gizmodo.com"
    "mashable.com"
    "buzzfeed.com"
    "vice.com"
    "ycombinator.com" # Hacker News
    "economist.com"
    "ft.com"
    "time.com"

    # Content mills / image-slop
    "quora.com"
    "imgur.com"
    "9gag.com"
    "tumblr.com"

    # Video (YouTube is the exception and is kept)
    "twitch.tv"
    "netflix.com"

    # Adult — the mainstream tail of the upstream NSFW list. Kept here so the
    # set is visible and greppable, not because the list misses these.
    "pornhub.com"
    "xvideos.com"
    "xnxx.com"
    "xhamster.com"
    "xhamster.desi"
    "redtube.com"
    "youporn.com"
    "spankbang.com"
    "spankbang.porn" # mirror of spankbang.com; not in the upstream list
    "beeg.com"
    "motherless.com"
    "eporner.com"
    "hqporner.com"
    "txxx.com"
    "tnaflix.com"
    "thumbzilla.com"
    "tube8.com"
    "4tube.com"
    "porntrex.com"
    "porn300.com"
    "porn.com"
    "sex.com"
    "onlyfans.com"
    "fanvue.com"
    "fapello.com"
    "erome.com"
    "chaturbate.com"
    "stripchat.com"
    "livejasmin.com"
    "bongacams.com"
    "cam4.com"
    "brazzers.com"
    "realitykings.com"
    "bangbros.com"
    "hanime.tv"
    "nhentai.net"
    "e621.net"
    "gelbooru.com"
    "rule34.xxx"
  ];

  # The other half: adult + malware domains from Hagezi, consumed as the
  # `local=/domain/` fragment that package builds (and self-checks with
  # `dnsmasq --test`), so a bad list fails a build rather than a boot.
  blocklists = pkgs.callPackage ../../packages/blocklists.nix { };
in

{
  networking.networkmanager.enable = true;

  # NetworkManager is left at its default DNS mode ON PURPOSE — do NOT set
  # `networking.networkmanager.dns = "dnsmasq"` here.
  #
  # The first attempt did, and it took the machine's DNS down completely. In
  # that mode NM stops writing the DHCP servers it discovers into resolvconf and
  # expects dnsmasq to already be the sole resolver — but dnsmasq learns its
  # upstream from `/etc/dnsmasq-resolv.conf`, which resolvconf fills from NM's
  # servers. With NM in "dnsmasq" mode that file is empty, so dnsmasq came up
  # with "no servers found in /etc/dnsmasq-resolv.conf, will retry": the
  # blocked names 404'd as intended, and *every other name* had nowhere to go.
  # A circular hand-off: NM wanted dnsmasq to answer, dnsmasq wanted NM to say
  # who to ask.
  #
  # Leaving NM in `default` mode breaks the circle and is the whole fix. NM
  # writes this wifi's DHCP servers into resolvconf on every connect; resolvconf
  # mirrors them into `/etc/dnsmasq-resolv.conf` (a subscriberFile below) and
  # prepends `127.0.0.1` to resolv.conf; dnsmasq answers the blocked names
  # itself and forwards the rest to whatever servers *this* network provided.
  # No fixed upstream is named anywhere, so it follows you between networks.
  #
  # The distraction block. `resolveLocalQueries` (the default) is what makes
  # dnsmasq the machine's first resolver at all: on it, nixpkgs prepends
  # 127.0.0.1 to resolv.conf and wires the resolvconf subscriber above. Each
  # `address = "/domain/"` (no IP) is one NXDOMAIN for that domain and all of
  # its subdomains; see `blockedSites`.
  services.dnsmasq = {
    enable = true;
    settings = {
      address = map (site: "/${site}/") blockedSites;

      # The upstream half, as one file instead of 555,692 settings entries:
      # `local=/name/` lines for the adult and threat-intel lists pinned in
      # ../../packages/blocklists.nix. Same wildcard semantics as `address`
      # above (NXDOMAIN for the name and every subdomain), because blocking
      # only the names a hosts file spells out leaks `www.pornhub.com` — see
      # the note in that package. A list because the module already puts the
      # resolvconf/upstream file in `conf-file`, and dnsmasq reads every one.
      conf-file = [ "${blocklists.conf}" ];
    };
  };

  # The Chromium half of the browser settings the DNS block depends on: DoH off
  # (a profile that resolves over DoH bypasses dnsmasq and the block with it)
  # and uBlock Origin force-installed over the whole family. This lives here and
  # not in home because home-manager's `programs.chromium` cannot install
  # extensions on Google Chrome and carries no policy surface; this NixOS module
  # writes `opt/chrome`, `chromium` and `brave` managed policies directly. The
  # Firefox half — uBlock, DoH off, and the YouTube Shorts filter — is in
  # ../home/toolkit.nix, beside the Firefox profile it configures.
  programs.chromium = {
    enable = true;
    extensions = [
      "cjpalhdlnbpafiamejdnhcphjbkeiagm" # uBlock Origin, from the Chrome Web Store
    ];
    extraOpts = {
      # DoH off on every profile, set where the UI can read but not casually
      # undo it. "off" = never use Secure DNS.
      DnsOverHttpsMode = "off";
    };
  };

  # Keep Wi-Fi powered up always. NetworkManager's default `wifi.powersave`
  # lets the adapter sleep on idle, which drops the connection while you walk
  # away. 2 = disable powersave (0 = use default, 1 = enable, 2 = disable).
  environment.etc."NetworkManager/conf.d/no-wifi-powersave.conf".text = ''
    [connection]
    wifi.powersave = 2
  '';

  networking.firewall = {
    enable = true;
    # Nothing listens. Port 22 was here for sshd, which is off below.
    allowedTCPPorts = [ ];
  };

  # sshd is off on purpose. This laptop joins untrusted networks and carries
  # the notes, keys and tokens; it is not a remote host. If that changes, turn
  # it back on keys-only — never with PasswordAuthentication, and never with
  # PermitRootLogin enabled.
  services.openssh.enable = false;
}
