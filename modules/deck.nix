{...}: {
  den.aspects.deck.homeManager = {...}: {
    home.username = "deck";
    home.homeDirectory = "/home/deck";
    home.stateVersion = "25.11";
    programs.home-manager.enable = true;
    home.packages = [];
  };
}
