{
  flake.modules.nixos.containers =
    {
      config,
      lib,
      pkgs,
      utils,
      ...
    }:
    let
      userName = config.modules.nixos.user.name;
      cfg_containers = config.modules.nixos.containers.services;
      cfg = cfg_containers.servarr;
      inherit (config.modules.nixos.containers) user dataDir mediaDir;
      inherit (cfg_containers) qbittorrent trawl;

      servarrServices = [
        "radarr"
        "sonarr"
        "prowlarr"
      ];

      # Replaced by the sops secret's content: by the sync, Bazarr and Recyclarr alike
      secret = name: { _secret = config.sops.secrets.${name}.path; };
      apiKey = name: secret "servarr/${name}";

      localUrl = name: "http://127.0.0.1:${toString cfg.containerPorts.${name}}";

      qbittorrentClient = fields: {
        match = "implementation";
        name = "qBittorrent";
        implementation = "QBittorrent";
        enable = true;
        priority = 1;
        fields = {
          host = qbittorrent.address;
          port = qbittorrent.containerPort;
          username = userName;
          password = secret "passwords/services";
        }
        // fields;
      };

      # Radarr and Sonarr: finished torrents leave qBittorrent once imported
      arrClient =
        fields:
        qbittorrentClient fields
        // {
          removeCompletedDownloads = true;
          removeFailedDownloads = true;
        };

      # Matched by definition, so a renamed indexer is updated rather than duplicated
      mkIndexer =
        {
          name,
          definitionName,
          implementation ? "Cardigann",
          flaresolverr ? false,
          fields ? { },
        }:
        {
          match = "definitionName";
          inherit
            name
            definitionName
            implementation
            fields
            ;
          enable = true;
          # "Standard"
          appProfileId = 1;
          priority = 25;
          tags = lib.optional flaresolverr "flaresolverr";
        };

      # Prowlarr pushes its indexers to them (full sync)
      mkApplication = name: {
        match = "implementation";
        name = lib.toSentenceCase name;
        implementation = lib.toSentenceCase name;
        syncLevel = "fullSync";
        fields = {
          prowlarrUrl = localUrl "prowlarr";
          baseUrl = localUrl name;
          apiKey = apiKey name;
        };
      };

      # What the sync brings each app to; anything undeclared is left alone
      syncState = {
        radarr = {
          url = "${localUrl "radarr"}/api/v3";
          key = apiKey "radarr";
          config = {
            # TRaSH's naming
            naming = {
              renameMovies = true;
              replaceIllegalCharacters = true;
              colonReplacementFormat = "smart";
              standardMovieFormat = "{Movie CleanTitle} {(Release Year)} [imdbid-{ImdbId}] - {{Edition Tags}} {[MediaInfo 3D]}{[Custom Formats]}{[Quality Full]}{[Mediainfo AudioCodec}{ Mediainfo AudioChannels]}{[MediaInfo VideoDynamicRangeType]}{[Mediainfo VideoCodec]}{-Release Group}";
              movieFolderFormat = "{Movie CleanTitle} ({Release Year}) [imdbid-{ImdbId}]";
            };
            mediamanagement = {
              # The Repack/Proper custom formats decide instead
              downloadPropersAndRepacks = "doNotPrefer";
              copyUsingHardlinks = true;
              deleteEmptyFolders = true;
              createEmptyMovieFolders = false;
              autoUnmonitorPreviouslyDownloadedMovies = false;
            };
          };
          rootFolders = [ "/media/Movies" ];
          resources.downloadclient = lib.optional qbittorrent.enable (arrClient {
            movieCategory = "radarr";
          });
        };

        sonarr = {
          url = "${localUrl "sonarr"}/api/v3";
          key = apiKey "sonarr";
          config = {
            naming =
              let
                details = "{[Custom Formats]}{[Quality Full]}{[Mediainfo AudioCodec}{ Mediainfo AudioChannels]}{[MediaInfo VideoDynamicRangeType]}{[Mediainfo VideoCodec]}{-Release Group}";
              in
              {
                renameEpisodes = true;
                replaceIllegalCharacters = true;
                # Smart replace
                colonReplacementFormat = 4;
                # Prefixed range
                multiEpisodeStyle = 5;
                standardEpisodeFormat = "{Series TitleYear} - S{season:00}E{episode:00} - {Episode CleanTitle:90} ${details}";
                dailyEpisodeFormat = "{Series TitleYear} - {Air-Date} - {Episode CleanTitle:90} ${details}";
                animeEpisodeFormat = "{Series TitleYear} - S{season:00}E{episode:00} - {absolute:000} - {Episode CleanTitle:90} {[Custom Formats]}{[Quality Full]}{[Mediainfo AudioCodec}{ Mediainfo AudioChannels]}{MediaInfo AudioLanguages}{[MediaInfo VideoDynamicRangeType]}[{Mediainfo VideoCodec }{MediaInfo VideoBitDepth}bit]{-Release Group}";
                seriesFolderFormat = "{Series TitleYear} [tvdbid-{TvdbId}]";
                seasonFolderFormat = "Season {season:00}";
                specialsFolderFormat = "Specials";
              };
            mediamanagement = {
              downloadPropersAndRepacks = "doNotPrefer";
              copyUsingHardlinks = true;
              deleteEmptyFolders = true;
              createEmptySeriesFolders = false;
              autoUnmonitorPreviouslyDownloadedEpisodes = false;
              episodeTitleRequired = "always";
            };
          };
          rootFolders = [ "/media/Shows" ];
          resources.downloadclient = lib.optional qbittorrent.enable (arrClient {
            tvCategory = "tv-sonarr";
          });
        };

        prowlarr = {
          url = "${localUrl "prowlarr"}/api/v1";
          key = apiKey "prowlarr";
          tags = [ "flaresolverr" ];
          resources = {
            downloadclient = lib.optional qbittorrent.enable (qbittorrentClient {
              category = "prowlarr";
            });
            indexerproxy = lib.optional trawl.enable {
              match = "implementation";
              name = "FlareSolverr";
              implementation = "FlareSolverr";
              tags = [ "flaresolverr" ];
              fields = {
                host = "${trawl.url}/";
                requestTimeout = 180;
              };
            };
            applications = map mkApplication [
              "radarr"
              "sonarr"
            ];
            indexer = map mkIndexer [
              {
                name = "1337x";
                definitionName = "1337x";
                flaresolverr = true;
                fields = {
                  # Magnet first, iTorrents as fallback
                  primarydownloadlink = 1;
                  # By seeders, descending
                  sort = 2;
                  type = 1;
                };
              }
              {
                name = "BT.etree";
                definitionName = "btetree";
                flaresolverr = true;
              }
              {
                name = "EZTV";
                definitionName = "eztv";
                flaresolverr = true;
              }
              {
                name = "Knaben";
                definitionName = "Knaben";
                implementation = "Knaben";
              }
              {
                name = "LimeTorrents";
                definitionName = "limetorrents";
                fields.primarydownloadlink = 1;
              }
              {
                name = "Nyaa.si";
                definitionName = "nyaasi";
                fields = {
                  prefer_magnet_links = true;
                  type = 1;
                };
              }
              {
                name = "RuTracker.org";
                definitionName = "RuTracker.org";
                implementation = "RuTracker";
                flaresolverr = true;
                fields = {
                  baseUrl = "https://rutracker.net/";
                  username = secret "rutracker/username";
                  password = secret "rutracker/password";
                };
              }
            ];
          };
        };
      };

      syncScript = pkgs.writeShellApplication {
        name = "servarr-sync";
        runtimeInputs = with pkgs; [
          coreutils
          curl
          jq
        ];
        text = builtins.readFile ./servarr-sync.sh;
      };
    in
    lib.mkMerge [
      {
        modules.nixos.containers.services.servarr = {
          uid = 7;
          containerPorts = {
            radarr = 7878;
            sonarr = 8989;
            prowlarr = 9696;
            bazarr = 6767;
          };
          dataDir = "/var/lib/servarr";
          vpn = "mask";
          # Recreated by the apps: logs and artwork (re-downloaded on the next refresh)
          excludeFromBackup = [
            "*/logs/**"
            "*/logs.db*"
            "*/MediaCover/**"
            "bazarr/log/**"
          ];

          userMounts = lib.mkMerge [
            {
              "/media" = {
                hostPath = mediaDir;
                isReadOnly = false;
              };
            }
            (lib.mkIf cfg_containers.qbittorrent.enable {
              "${cfg_containers.qbittorrent.dataDir}/downloads" = {
                hostPath = "${dataDir}/qbittorrent/downloads";
                isReadOnly = false;
              };
            })
          ];

          secrets =
            lib.genAttrs
              (
                map (name: "servarr/${name}") servarrServices
                ++ [
                  "passwords/services"
                  "rutracker/username"
                  "rutracker/password"
                  "opensubtitles/username"
                  "opensubtitles/password"
                ]
              )
              (_: {
                mount = true;
              });
          templates."servarr-env".content = lib.concatMapStrings (
            name: "${lib.toUpper name}__AUTH__APIKEY=${config.sops.placeholder."servarr/${name}"}\n"
          ) servarrServices;
        };
      }
      (lib.mkIf cfg.enable {
        containers.servarr = {
          config = {
            services = lib.mkMerge [
              (
                let
                  mkService =
                    name:
                    {
                      enable = true;
                      dataDir = "${cfg.dataDir}/${name}";
                      settings = {
                        server.port = cfg.containerPorts.${name};
                        log.level = "info";
                        auth = {
                          method = "Forms";
                          required = "Enabled";
                        };
                      };
                      environmentFiles = [ config.sops.templates."servarr-env".path ];
                    }
                    // lib.optionalAttrs (name != "prowlarr") {
                      inherit (user) user group;
                    };
                in
                lib.genAttrs servarrServices mkService
              )
              {
                bazarr = {
                  enable = true;
                  dataDir = "${cfg.dataDir}/bazarr";
                  settings = {
                    general = {
                      port = cfg.containerPorts.bazarr;
                      # Against DNS rebinding: the LAN port mapping, Homepage's monitor and local use
                      allowed_hosts = [
                        config.modules.nixos.networking.staticIp
                        cfg.address
                        "127.0.0.1"
                        "localhost"
                      ];
                      use_radarr = true;
                      use_sonarr = true;
                      enabled_providers = [
                        "opensubtitlescom"
                        "gestdown"
                        "subf2m"
                        "subsource"
                      ];
                      # The first language profile, for new movies and series
                      movie_default_enabled = true;
                      movie_default_profile = 1;
                      serie_default_enabled = true;
                      serie_default_profile = 1;
                      use_embedded_subs = true;
                      adaptive_searching = true;
                      upgrade_subs = true;
                      minimum_score = 85;
                      minimum_score_movie = 80;
                    };
                    subsync = {
                      use_subsync = true;
                      # Hash and release matches are already timed; sync only the weaker ones (TRaSH's values)
                      use_subsync_threshold = true;
                      subsync_threshold = 96;
                      use_subsync_movie_threshold = true;
                      subsync_movie_threshold = 86;
                      # Fix 25 vs 23.976 fps subtitles (4.3%), but reject wilder scales as spurious
                      no_fix_framerate = false;
                      gss = true;
                      quality_max_framerate_deviation = 0.05;
                    };
                    auth = {
                      type = "form";
                      username = userName;
                      # Bazarr compares the MD5 of what's typed
                      password._secret = "/run/bazarr-auth/password";
                    };
                    radarr = {
                      ip = "127.0.0.1";
                      port = cfg.containerPorts.radarr;
                      apikey = apiKey "radarr";
                    };
                    sonarr = {
                      ip = "127.0.0.1";
                      port = cfg.containerPorts.sonarr;
                      apikey = apiKey "sonarr";
                    };
                    opensubtitlescom = {
                      username = secret "opensubtitles/username";
                      password = secret "opensubtitles/password";
                      use_hash = true;
                    };
                  };
                  inherit (user) user group;
                };

                # TRaSH's 1080p profiles, custom formats and quality sizes
                recyclarr = {
                  enable = true;
                  configuration =
                    let
                      common = name: {
                        base_url = localUrl name;
                        api_key = apiKey name;
                        delete_old_custom_formats = true;
                      };
                      profile = trash_id: {
                        inherit trash_id;
                        reset_unmatched_scores.enabled = true;
                      };
                      groups = map (trash_id: {
                        inherit trash_id;
                      });
                    in
                    {
                      radarr.movies = common "radarr" // {
                        quality_definition.type = "movie";
                        # HD Bluray + WEB
                        quality_profiles = [ (profile "d1d67249d3890e49bc12e275d989a7e9") ];
                        custom_format_groups.add = groups [
                          # [Optional] Golden Rule HD
                          "f8bf8eab4617f12dfdbd16303d8da245"
                          # [Unwanted] Unwanted Formats
                          "a3ac6af01d78e4f21fcb75f601ac96df"
                        ];
                      };
                      sonarr.series = common "sonarr" // {
                        quality_definition.type = "series";
                        # WEB-1080p
                        quality_profiles = [ (profile "72dae194fc92bf828f32cde7744e51a1") ];
                        custom_format_groups.add = groups [
                          # [Optional] Golden Rule HD
                          "158188097a58d7687dee647e04af0da3"
                          # [Streaming Services] HD/UHD boost
                          "85fae4a2294965b75710ef2989c850eb"
                          # [Unwanted] Unwanted Formats
                          "59c3af66780d08332fdc64e68297098f"
                        ];
                      };
                    };
                };
              }
            ];

            systemd.services =
              let
                arrUnits = map (name: "${name}.service") servarrServices;
                # multi-user.target would wait for these oneshots, past nspawn's 1 min start timeout
                notBlockingBoot = {
                  unitConfig.DefaultDependencies = false;
                  conflicts = [ "shutdown.target" ];
                  before = [ "shutdown.target" ];
                };
              in
              {
                servarr-sync = notBlockingBoot // {
                  description = "Bring Radarr, Sonarr and Prowlarr to the declared settings";
                  after = arrUnits;
                  wants = arrUnits;
                  wantedBy = [ "multi-user.target" ];
                  restartTriggers = [ (builtins.toJSON syncState) ];
                  serviceConfig = {
                    Type = "oneshot";
                    RuntimeDirectory = "servarr-sync";
                    RuntimeDirectoryMode = "0700";
                    StateDirectory = "servarr-sync";
                    StateDirectoryMode = "0700";
                    UMask = "0077";
                  };
                  script = ''
                    ${utils.genJqSecretsReplacementSnippet syncState "/run/servarr-sync/state.json"}
                    ${lib.getExe syncScript} /run/servarr-sync/state.json
                  '';
                };

                recyclarr = notBlockingBoot // {
                  # After the sync waited for the APIs, and on every boot besides its timer
                  after = [ "servarr-sync.service" ];
                  wants = [ "servarr-sync.service" ];
                  wantedBy = [ "multi-user.target" ];
                };

                bazarr-auth-hash = {
                  description = "Hash Bazarr's login password";
                  before = [ "bazarr.service" ];
                  requiredBy = [ "bazarr.service" ];
                  serviceConfig = {
                    Type = "oneshot";
                    RemainAfterExit = true;
                    RuntimeDirectory = "bazarr-auth";
                    RuntimeDirectoryMode = "0700";
                    UMask = "0077";
                  };
                  script = ''
                    password=$(<${config.sops.secrets."passwords/services".path})
                    printf '%s' "$password" | md5sum | cut -d ' ' -f 1 >"$RUNTIME_DIRECTORY/password"
                  '';
                };
              };
          };
        };
      })
    ];
}
