resource "fly_app" "tuwunel" {
  name = var.fly_app_name
  org  = var.fly_app_org

  lifecycle {
    prevent_destroy = true
  }
}

resource "fly_volume" "tuwunel_data" {
  app                 = fly_app.tuwunel.name
  name                = var.fly_volume_name
  region              = var.fly_region
  size_gb             = var.fly_volume_size_gb
  encrypted           = true
  fstype              = "ext4"
  snapshot_retention  = 5
  auto_backup_enabled = true
  require_unique_zone = true

  lifecycle {
    prevent_destroy = true
  }
}

resource "fly_machine" "tuwunel" {
  app    = fly_app.tuwunel.name
  name   = var.fly_machine_name
  region = var.fly_region
  image  = var.fly_machine_image

  env = {
    TUWUNEL_CONFIG = "/data/tuwunel.toml"
  }

  guest {
    cpu_kind  = "shared"
    cpus      = 1
    memory_mb = 512
  }

  # Fly's live config also carries FLY_PROCESS_GROUP and PRIMARY_REGION in env,
  # which are injected by flyctl; the provider schema models only the explicit
  # env map above.

  mount {
    volume = fly_volume.tuwunel_data.id
    path   = "/data"
    name   = var.fly_volume_name
  }

  service {
    internal_port = 8008
    protocol      = "tcp"
    autostart     = true
    autostop      = "off"

    # The provider schema does not expose force_https or
    # min_machines_running. The live machine has force_https=true on port 80
    # and min_machines_running=1; an apply from this config would omit them.
    port {
      port     = 80
      handlers = ["http"]
    }

    port {
      port     = 443
      handlers = ["http", "tls"]
    }

    # The provider schema does not expose service check grace_period; the live
    # check uses grace_period=60s.
    check {
      type     = "http"
      method   = "GET"
      path     = "/_matrix/client/versions"
      interval = "30s"
      timeout  = "5s"
    }
  }

  restart {
    policy      = "on-failure"
    max_retries = 10
  }

  stop_config {
    signal  = "SIGTERM"
    timeout = "30s"
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "fly_cert" "matrix" {
  app      = fly_app.tuwunel.name
  hostname = var.matrix_hostname
}

resource "fly_ip" "shared_v4" {
  app  = fly_app.tuwunel.name
  type = "shared_v4"

  lifecycle {
    # ImportState infers public_v4 from the address shape and Read never
    # updates type; without ignoring the type attribute, the first plan after
    # import would propose replacing the live shared IPv4 address.
    ignore_changes = [type]
  }
}

resource "fly_ip" "public_v6" {
  app  = fly_app.tuwunel.name
  type = "public_v6"
}

resource "fly_secret" "registration_token" {
  app              = fly_app.tuwunel.name
  name             = "TUWUNEL_REGISTRATION__TOKEN"
  value_wo         = var.tuwunel_registration_token
  value_wo_version = sha256(var.tuwunel_registration_token)

  lifecycle {
    prevent_destroy = true
  }
}

resource "fly_secret" "registration_enable" {
  app              = fly_app.tuwunel.name
  name             = "TUWUNEL_REGISTRATION__ENABLE"
  value_wo         = "true"
  value_wo_version = "true"

  lifecycle {
    prevent_destroy = true
  }
}

resource "fly_secret" "registration_grant_admin_to_first_user" {
  app              = fly_app.tuwunel.name
  name             = "TUWUNEL_REGISTRATION__GRANT_ADMIN_TO_FIRST_USER"
  value_wo         = "false"
  value_wo_version = "false"

  lifecycle {
    prevent_destroy = true
  }
}

resource "fly_secret" "registration_guests_enable" {
  app              = fly_app.tuwunel.name
  name             = "TUWUNEL_REGISTRATION__GUESTS__ENABLE"
  value_wo         = "false"
  value_wo_version = "false"

  lifecycle {
    prevent_destroy = true
  }
}

resource "fly_secret" "registration_open_registration" {
  app              = fly_app.tuwunel.name
  name             = "TUWUNEL_REGISTRATION__YES_I_AM_VERY_VERY_SURE_I_WANT_AN_OPEN_REGISTRATION_SERVER_PRONE_TO_ABUSE"
  value_wo         = "false"
  value_wo_version = "false"

  lifecycle {
    prevent_destroy = true
  }
}
