{ lib, config, options, pkgs, userConfig, ... }:

let
  cfg = config.mine.home.browsers;
in
{
  config = lib.mkMerge [
    (lib.optionalAttrs (options ? sops) {
      sops.secrets."firefox_sync" = lib.mkIf (cfg.firefoxSync.enable && config.mine.sops.available) {
        owner = config.users.users.${userConfig.username}.name;
      };
    })
    {
      home-manager.users.${userConfig.username} = {
        home.packages = with pkgs; [
          ungoogled-chromium
        ];
        programs.firefox = {
          enable = true;
          configPath = ".config/mozilla/firefox";
          profiles."default" = {
            id = 0;
            search = {
              default = "ddg";
              force = true;
              engines = {
                "Nix Options" = {
                  urls = [{
                    template = "https://search.nixos.org/options?channel=unstable";
                    params = [
                      { name = "query"; value = "{searchTerms}"; }
                    ];
                  }];
                  icon = "https://searh.nixos.org/favicon.png";
                  updateInterval = 24 * 60 * 60 * 1000;
                  definedAliases = [ "@no" ];
                };
                "Nix Packages" = {
                  urls = [{
                    template = "https://search.nixos.org/packages?channel=unstable";
                    params = [
                      { name = "query"; value = "{searchTerms}"; }
                    ];
                  }];
                  icon = "https://searh.nixos.org/favicon.png";
                  updateInterval = 24 * 60 * 60 * 1000;
                  definedAliases = [ "@np" ];
                };
                "ddg".metaData.hidden = false;
                "google".metaData.hidden = true;
                "amazondotcom-us".metaData.hidden = false;
                "bing".metaData.hidden = true;
                "ebay".metaData.hidden = false;
              };
            };
            settings = lib.mkMerge [
              {
                app = {
                  shield.optoutstudies.enabled = false;
                  normandy = {
                    api_url = "";
                    enabled = false;
                  };
                };

                browser = {
                  crashReports.enabled = false;
                  discovery.enabled = false;
                  download = {
                    dir = "$HOME/Downloads";
                    folderList = 2;
                  };
                  newtab.url = "about:blank";
                  newtabpage = {
                    enabled = false;
                    activity-stream = {
                      showSponsoredTopSites = false;
                      feeds.section.topstories = false;
                      feeds.discoverystreamfeed = false;
                      showSponsored = false;
                    };
                  };
                  preferences.defaultPerformanceSettings.enabled = false;
                  search = {
                    defaultenginename = "ddg";
                    suggest.enabled = false;
                    showOneOffButtons = false;
                  };
                  startup = {
                    homepage = "about:blank";
                    page = 0;
                  };
                  urlbar = {
                    placeholderName = "DuckDuckGo";
                    suggest = {
                      searches = false;
                      history = false;
                      bookmark = false;
                      openpage = false;
                      topsites = false;
                    };
                  };
                  formfill.enable = false;
                  ping-centre.telemetry = false;
                  tabs.crashReporting.sendReport = false;
                };

                datareporting = {
                  healthreport.uploadEnabled = false;
                  policy.dataSubmissionEnabled = false;
                };

                dom.security.https_only_mode = true;

                extensions = {
                  getAddons.showPane = false;
                  noNewNetPrefsMigrate = true;
                  pocket.enabled = false;
                  formautofill = {
                    addresses.enabled = false;
                    creditCards.enabled = false;
                  };
                };

                general.smoothScroll = true;

                layers.acceleration.disabled = true;

                media.peerconnection.enabled = false;

                network = {
                  cookie = {
                    cookieBehavior = 1;
                    cookiePrefetch = 0;
                    lifetimePolicy = 2;
                  };
                  dns.disablePrefetch = true;
                  prefetch-next = false;
                  predictor = {
                    enabled = false;
                    enable-prefetch = false;
                  };
                };

                privacy = {
                  clearOnShutdown = {
                    cache = true;
                    cookies = true;
                    formData = false;
                    history = false;
                  };
                  cpd = {
                    enabled = true;
                    excludedDomains = "";
                  };
                  donottrackheader.enabled = true;
                  restrict3rdpartycookies = true;
                  trackingprotection = {
                    cryptomining.enabled = true;
                    enabled = true;
                    socialmedia.enabled = true;
                    fingerprinting.enabled = true;
                  };
                  firstparty.isolate = true;
                  resistFingerprinting = true;
                  partition.network_state = true;
                };

                signon.rememberSignons = false;

                toolkit.telemetry = {
                  enabled = false;
                  archive.enabled = false;
                  bhrPing.enabled = false;
                  firstShutdownPing.enabled = false;
                  newProfilePing.enabled = false;
                  reportingpolicy.firstRun = false;
                  shutdownPingSender.enabled = false;
                  unified = false;
                  updatePing.enabled = false;
                };

                ui.systemUsesDarkTheme = 1;

                geo.enabled = false;

                breakpad.reportURL = "";
              }
              (lib.mkIf cfg.firefoxSync.enable {
                identity.sync = {
                  enabled = true;
                  username = "$(cat /run/secrets/firefox_sync)";
                  engine = {
                    addons = true;
                    addresses = true;
                    creditcards = true;
                    extensions = true;
                    forms = true;
                    history = true;
                    passwords = true;
                    payments = true;
                    prefs = true;
                    tabs = true;
                  };
                };
              })
            ];
          };
        };
      };
    }
  ];
}
