-- WirePlumber
--
-- Copyright © 2023 Collabora Ltd.
--    @author Ashok Sidipotu <ashok.sidipotu@collabora.com>
--
-- SPDX-License-Identifier: MIT

-- Pinned from WirePlumber 0.5.19 monitors/v4l2/create-device.lua with a local
-- activation watchdog because upstream 0.5.19 lacks one. Remove this copy
-- once upstream bounds activate() with a timeout.

cutils = require ("common-utils")
mutils = require ("monitor-utils")

log = Log.open_topic ("s-monitors-v4l2")

config = {}
config.rules = Conf.get_section_as_json ("monitor.v4l2.rules", Json.Array {})

function createV4l2camNode (parent, id, type, factory, properties)
  mutils:register_cam_node (parent, id, factory, properties)
end

AsyncEventHook {
  name = "monitor/v4l2/create-device",
  after = "monitor/v4l2/name-device",
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "create-v4l2-device" },
    },
  },
  steps = {
    start = {
      next = "none",
      execute = function (event, transition)
        local properties = event:get_data ("device-properties")
        local factory = event:get_data ("factory")
        local parent = event:get_subject ()
        local id = event:get_data ("device-sub-id")

        -- apply properties from rules defined in JSON .conf file
        properties = JsonUtils.match_rules_update_properties (config.rules, properties)

        if cutils.parseBool (properties ["device.disabled"]) then
          log:notice ("V4L2 device " .. properties["device.name"] .. " disabled")
          transition:advance ()
          return
        end

        -- create the device
        local device = SpaDevice (factory, properties)
        if device == nil then
          transition:return_error ("Failed to create '" .. factory .. "' device")
          return
        end

        -- handle signals
        device:connect ("create-object", createV4l2camNode)

        -- activate the device
        local finished = false
        Core.timeout_add (5000, function ()
          if finished then
            return false
          end
          finished = true
          transition:return_error ("Timed out after 5000 ms activating V4L2 device '" ..
              tostring (properties ["device.name"]) .. "'")
          return false
        end)

        device:activate (Features.ALL, function (d, e)
          if finished then
            return
          end
          finished = true
          if e ~= nil then
            transition:return_error ("Failed to activate V4L2 device " ..
                tostring (properties ["device.name"]) .. ": " .. e)
            return
          end

          parent:store_managed_object (id, device)
          transition:advance ()
        end)
      end
    }
  }
}:register ()
