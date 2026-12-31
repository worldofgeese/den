{inputs, ...}: {
  den.aspects.deck.homeManager = {pkgs, ...}: {
    home.username = "deck";
    home.homeDirectory = "/home/deck";
    home.stateVersion = "25.11";
    programs.home-manager.enable = true;
    # A multi-user installation also needs these keys in the daemon config.
    nix = {
      package = pkgs.nix;
      settings.experimental-features = ["nix-command" "flakes"];
      extraOptions = builtins.readFile ../nix-caches.conf;
    };
    home.packages = [inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex];
  };
}
