{
  den,
  inputs,
  ...
}: {
  den.aspects.server.nixos = {pkgs, ...}: {
    nix.settings.experimental-features = ["nix-command" "flakes"];
    nix.extraOptions = builtins.readFile ../nix-caches.conf;
    nix.gc.automatic = true;
    nix.gc.options = "--delete-older-than 8d";
    nixpkgs.config.allowUnfree = true;

    environment.systemPackages = with pkgs; [
      gitMinimal
      vim
      # Superlogical Rex CLI/server for personal remote sessions over SSH.
      inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex
    ];

    services.openssh.enable = true;
  };
}
