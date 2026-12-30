{inputs, ...}: {
  den.aspects.deck.homeManager = {pkgs, ...}: {
    home.username = "deck";
    home.homeDirectory = "/home/deck";
    home.stateVersion = "25.11";
    programs.home-manager.enable = true;
    home.packages = [inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex];
  };
}
