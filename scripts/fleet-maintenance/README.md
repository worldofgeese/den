# Mother recovery checkpoint: moved to openclaw-config

The checkpoint code, its tests, the Swamp model and workflow, and the
`mother-recovery-checkpoint` service and timer now live in the openclaw-config
repository (`kypris/openclaw-config` on Forgejo), because they run on
loving-kypris (bead home-manager-832c.8.9.2):

- `fleet-maintenance/`: `mother_checkpoint.py`, `mother_recovery.py`,
  `checkpoint-heartbeat.sh`, the README with the procedure, the tests and `swamp/`.
- `systemd/user/mother-recovery-checkpoint.{service,timer}`: the unit, with
  `OnFailure=fleet-alert@%n.service`, which alerts on Telegram within minutes
  (bead home-manager-832c.8.9.1).

The installed copies on loving-kypris are checked against that checkout every
day: `./quadlet-drift.py --host` and `host-drift.timer`. Change the code there,
not here. The paphos side of the heartbeat stays in this repository
(`modules/paphos/ops.nix`).
