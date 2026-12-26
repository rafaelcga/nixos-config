{ caddy }:
let
  plugins = [
    "github.com/caddy-dns/porkbun@v0.3.1"
    "github.com/hslatman/caddy-crowdsec-bouncer/http@v0.15.2"
    "github.com/hslatman/caddy-crowdsec-bouncer/appsec@v0.15.2"
    "github.com/hslatman/caddy-crowdsec-bouncer/layer4@v0.15.2"
  ];
in
caddy.withPlugins {
  inherit plugins;
  hash = "sha256-IkeVfrnLCtm2tuw+8XhK5Rs2OVHBUmH6FyKXkm0S9Fk=";
  doInstallCheck = false;
}
