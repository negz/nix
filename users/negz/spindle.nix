# spindle, my Coder workspace from github.com/upbound/coder, running my user
# configuration standalone. The workspace's user is coder, and it serves
# opencode itself, with its password in the same place bottle keeps it.
{ ... }:

{
  home = {
    username = "coder";
    homeDirectory = "/home/coder";

    # Run a TUI against the workspace's opencode server, as on bottle.
    shellAliases.oc = "OPENCODE_PASSWORD=$(<$HOME/secret/opencode-server-password) opencode --server http://127.0.0.1:4096";
  };

  targets.genericLinux.enable = true;
}
