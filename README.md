# Bloom Talents

For DPS specs. Shows the most used talent builds of the Warcraft Logs top 100 for your spec, for each
raid boss on Normal, Heroic and Mythic, and imports builds into Talent Loadout Ex in one click.

## Install

In WowUp, choose Get Addons, Install from URL, and paste the address of this GitHub repository.
WowUp then updates it like any other addon. No key, Python or other setup is needed.

## How the data gets here

WoW addons cannot use the internet. A scheduled GitHub job (`.github/workflows/update.yml`)
fetches the specs in turn, as fast as the hourly API limit allows, and publishes the addon once a day. The game and the
people who install the addon never use the Warcraft Logs API.

The job needs two repository secrets, from https://www.warcraftlogs.com/api/clients/:
`WCL_CLIENT_ID` and `WCL_CLIENT_SECRET`. API terms:
https://www.archon.gg/wow/articles/help/rpg-logs-api-terms-of-service

## In the game

1. Open your talents and click **WCL Top 100 Builds**, above the loadout dropdown (or type `/bloom`).
2. Pick a boss and a difficulty.
3. Click **Apply** to switch to a build now, or **Import** to only save it.

Both save the build in Talent Loadout Ex, in the group "Warcraft Logs Top 100". The button at the
bottom saves the #1 build of every boss at once.

Importing again updates the builds from before. If you saved your own talents over
one, it is left alone.

## Running the updater yourself

Not needed normally. `Update Talents.cmd` (Python 3) fetches data on your own PC with your own
key, for example `"Update Talents.cmd" --specs "frost mage, holy paladin"`. See `--help`.
