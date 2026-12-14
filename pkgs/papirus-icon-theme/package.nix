{
  papirus-icon-theme,
  fetchFromGitHub,
}:

# Tracks the upstream default branch, ahead of the nixpkgs release
papirus-icon-theme.overrideAttrs {
  version = "20260801-unstable-2026-12-13";

  src = fetchFromGitHub {
    owner = "PapirusDevelopmentTeam";
    repo = "papirus-icon-theme";
    rev = "e37bfc3183379430e26bf46769c7e8cd715a8c10";
    hash = "sha256-+rmo9sLcvYQ5TTL7y/upTzlwBGSSnd0/3r3wWciPeKc=";
  };
}
