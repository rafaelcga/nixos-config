{ lib, localLib }:
let
  mkServiceData =
    name: data:
    let
      defaultData = {
        displayName = localLib.capitalizeFirst name;
        icon = name;
        description = "";
        type = name;
        container = name;
        apiAuth = null; # key or password
        protocol = "http";
        extraUrlPath = "";
        widgetFields = [ ];
        extraConfig = { };
      };
    in
    lib.recursiveUpdate defaultData data;
in
lib.mapAttrs mkServiceData {
  radarr = {
    description = "Movie collection manager";
    container = "servarr";
    apiAuth = "key";
    widgetFields = [
      "wanted"
      "queued"
      "movies"
    ];
  };

  sonarr = {
    description = "TV series collection manager";
    container = "servarr";
    apiAuth = "key";
    widgetFields = [
      "wanted"
      "queued"
      "series"
    ];
  };

  prowlarr = {
    description = "Indexer manager and proxy";
    container = "servarr";
    apiAuth = "key";
    widgetFields = [
      "numberOfGrabs"
      "numberOfQueries"
      "numberOfFailGrabs"
      "numberOfFailQueries"
    ];
  };

  bazarr = {
    description = "Subtitle downloader and manager for Servarr";
    container = "servarr";
  };

  qbittorrent = {
    displayName = "qBittorrent";
    description = "BitTorrent client";
    apiAuth = "password";
    widgetFields = [
      "leech"
      "download"
      "seed"
      "upload"
    ];
    extraConfig = {
      enableLeechProgress = true;
      enableLeechSize = true;
    };
  };

  jellyfin = {
    description = "Media streaming server";
  };

  navidrome = {
    description = "Music streaming server";
  };

  soulsync = {
    displayName = "SoulSync";
    icon = "https://raw.githubusercontent.com/Nezreka/SoulSync/main/webui/static/favicon.png";
    description = "Music discovery, downloads and library manager";
  };

  slskd = {
    description = "Soulseek client";
    apiAuth = "key";
    widgetFields = [
      "slskStatus"
      "downloads"
      "uploads"
      "sharedFiles"
    ];
  };

  ddns-updater = {
    displayName = "DNS Updater";
    description = "Dynamic DNS record updater";
  };

  adguard = {
    displayName = "AdGuard Home";
    icon = "adguard-home";
    description = "Network-wide ad-blocking DNS server";
    apiAuth = "password";
    widgetFields = [
      "queries"
      "blocked"
      "filtered"
      "latency"
    ];
  };

  unmanic = {
    description = "Library optimiser";
    widgetFields = [
      "active_workers"
      "total_workers"
      "records_total"
    ];
  };

  trilium = {
    description = "Personal knowledge base through notes";
  };

  firefly-iii = {
    displayName = "Firefly III";
    description = "Personal finance manager";
  };

  firefly-iii-importer = {
    displayName = "Firefly III Importer";
    icon = "firefly-iii";
    description = "Bank imports into Firefly III";
    container = "firefly-iii";
  };

  ntfy = {
    description = "Push notifications";
  };

  trawl = {
    icon = "https://docs.trawl.germondai.com/logo-dark.svg";
    description = "Self-hosted scraping engine";
    extraUrlPath = "/dashboard";
  };

  cobalt = {
    description = "Media downloader";
  };

  convertx = {
    displayName = "ConvertX";
    icon = "https://raw.githubusercontent.com/C4illin/ConvertX/main/public/apple-touch-icon.png";
    description = "Self-hosted online file converter";
  };
}
