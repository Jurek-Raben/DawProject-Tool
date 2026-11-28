-------------------------------------------------------------------------------
-- MRatio Sidechain Sends, interprets a Melda MRatio as first effect of a
-- track, which is fed by sidechain devices of other tracks, as a send track.
-- by Jurek Raben
--
-- Licensed under CC Attribution-NonCommercial-ShareAlike 4.0 International
-- Info here: https://creativecommons.org/licenses/by-nc-sa/4.0/
--
-- In Renoise, a track can be used like a send track by a sidechain device
-- sending into its first effect, a MRatio. In the project, the track becomes
-- an effect channel without the MRatio, and each sidechain device becomes a
-- send of its track to that channel.
-------------------------------------------------------------------------------

class "MRatioSidechainSends"

local MRATIO_CLASS_ID = '4D656C646170726F4D5261744D526174'
local VST3_EFFECT_PATH_PREFIX = 'Audio/Effects/VST3/'
-- the device index of the first effect after the mixer
local MRATIO_DEVICE_INDEX = 2

local function isMRatio(device)
  local path = device.device_path
  if (string.sub(path, 1, #VST3_EFFECT_PATH_PREFIX) ~= VST3_EFFECT_PATH_PREFIX) then
    return false
  end
  if (string.upper(string.sub(path, #VST3_EFFECT_PATH_PREFIX + 1)) == MRATIO_CLASS_ID) then
    return true
  end
  local identifier = DeviceHelpers:getActivePresetDataContent(device, 'PluginIdentifier')
  return identifier ~= nil and string.upper(identifier) == MRATIO_CLASS_ID
end

-- The parameters of a sidechain device, in the order of its song XML (like the ones of the send device)
local SIDECHAIN_AMOUNT = 1
local SIDECHAIN_PAN = 2
local SIDECHAIN_DESTINATION_CHAIN = 3
local SIDECHAIN_DESTINATION_EFFECT = 4

local function isSidechainDevice(device)
  if (string.find(string.lower(device.device_path), 'sidechain', 1, true) ~= nil) then
    return true
  end
  return string.find(device.active_preset_data, 'type="SideChainDevice"', 1, true) ~= nil
end

-- The settings of a sidechain device, or nil if the device is none. The routing is no part of the preset
-- data, so the parameters are read.
local function readSidechain(device)
  if (not isSidechainDevice(device) or #device.parameters < SIDECHAIN_DESTINATION_EFFECT) then
    return nil
  end
  local destinationChain = device:parameter(SIDECHAIN_DESTINATION_CHAIN).value
  local destinationEffect = device:parameter(SIDECHAIN_DESTINATION_EFFECT).value
  return {
    -- both are zero based, the effect index counts the mixer as 0
    destinationTrackIndex = math.floor(destinationChain + 0.5) + 1,
    destinationDeviceIndex = math.floor(destinationEffect + 0.5) + 1,
    amount = device:parameter(SIDECHAIN_AMOUNT).value,
    pan = device:parameter(SIDECHAIN_PAN).value,
    isActive = device.is_active,
  }
end

-- With isAnalysisOnly, the song is analysed independent of the option, e.g. for the export dialog
function MRatioSidechainSends:__init(config, isAnalysisOnly)
  -- the tracks that become send tracks, by their index
  self.sendTargets = {}
  -- the sends of a track, by its index, each as { deviceIndex, destinationTrackIndex, amount, pan, isActive }
  self.sendsByTrack = {}

  if (config['interpretMRatioSidechainAsSend'] ~= true and not isAnalysisOnly) then
    return
  end

  local masterIndex = Song.sequencer_track_count + 1
  local sidechainsByTrack = {}
  for trackIndex, track in ipairs(Song.tracks) do
    for deviceIndex = 2, #track.devices do
      local sidechain = readSidechain(track:device(deviceIndex))
      if (sidechain ~= nil) then
        local destinationTrack = Song.tracks[sidechain.destinationTrackIndex]
        if (sidechain.destinationDeviceIndex == MRATIO_DEVICE_INDEX and destinationTrack ~= nil and
              sidechain.destinationTrackIndex ~= masterIndex and
              sidechain.destinationTrackIndex ~= trackIndex and
              #destinationTrack.devices >= MRATIO_DEVICE_INDEX and
              isMRatio(destinationTrack:device(MRATIO_DEVICE_INDEX))) then
          sidechain.deviceIndex = deviceIndex
          sidechainsByTrack[trackIndex] = sidechainsByTrack[trackIndex] or {}
          table.insert(sidechainsByTrack[trackIndex], sidechain)
          self.sendTargets[sidechain.destinationTrackIndex] = true
        end
      end
    end
  end
  self.sendsByTrack = sidechainsByTrack

  if (isAnalysisOnly) then
    return
  end
  for trackIndex in pairs(self.sendTargets) do
    print('info: track ' .. SongHelpers:getTrackLabel(trackIndex) ..
      ' is exported as send track, since its MRatio is fed by sidechain devices')
  end
end

-- The number of tracks that become send tracks
function MRatioSidechainSends:countSendTargets()
  local count = 0
  for _ in pairs(self.sendTargets) do
    count = count + 1
  end
  return count
end

-- Whether the track becomes a send track
function MRatioSidechainSends:isSendTarget(trackIndex)
  return self.sendTargets[trackIndex] == true
end

-- Whether the device is the MRatio of a send track, which is left out
function MRatioSidechainSends:isSkippedDevice(trackIndex, deviceIndex)
  return deviceIndex == MRATIO_DEVICE_INDEX and self:isSendTarget(trackIndex)
end

-- The sends of a track for the XML, like the ones of the send devices
function MRatioSidechainSends:generateSendsForXML(trackIndex)
  local sendObjects = {}
  for _, sidechain in ipairs(self.sendsByTrack[trackIndex] or {}) do
    sendObjects[#sendObjects + 1] = {
      _attr = {
        destination = 'channel' .. sidechain.destinationTrackIndex,
        type = 'post',
        id = 'send' .. trackIndex .. '-' .. sidechain.deviceIndex,
      },
      Enable = { _attr = { value = sidechain.isActive and 'true' or 'false' } },
      Volume = { _attr = { max = 1, min = 0, unit = "linear", value = sidechain.amount } },
      Pan = { _attr = { max = 1, min = 0, unit = "normalized", value = sidechain.pan } },
    }
  end
  return sendObjects
end
