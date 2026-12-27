{ caddy }:
let
  plugins = [
    "github.com/caddy-dns/porkbun@v0.3.1"
    "github.com/hslatman/caddy-crowdsec-bouncer/http@v0.15.2"
    "github.com/hslatman/caddy-crowdsec-bouncer/appsec@v0.15.2"
  ];
in
caddy.withPlugins {
  inherit plugins;
  hash = "sha256-bB2lpOd61KxF6ozgAIyHXXucKb5FDKy7X7w4MCN0Gk0=";
  doInstallCheck = false; # Fails on plugins in a subdirectory of their module
}
