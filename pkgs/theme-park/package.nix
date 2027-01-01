{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
}:

# $out/share/theme-park/css, laid out as served from theme-park.dev
stdenvNoCC.mkDerivation {
  pname = "theme-park";
  version = "1.25.1-unstable-2027-01-01";

  src = fetchFromGitHub {
    owner = "themepark-dev";
    repo = "theme.park";
    rev = "53b70150f3500356baaafeba26f06f99d6c1eb63";
    hash = "sha256-6og/Rh8/EJkwq8TqbRN+Vi8nPDyz2tsIHPzGobVAvhs=";
  };

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out/share/theme-park
    cp -r css $out/share/theme-park/

    runHook postInstall
  '';

  meta = {
    description = "Custom themes for self-hosted web apps";
    homepage = "https://github.com/themepark-dev/theme.park";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
  };
}
