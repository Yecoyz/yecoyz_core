fx_version 'cerulean'
game 'gta5'
lua54 'yes'

author 'Yecoyz'
description 'Shared framework layer, callback system, notifications and interactions for the yecoyz resources'
version '1.18.1'

-- Resources load the API with: shared_script '@yecoyz_core/import.lua' and dependency 'yecoyz_core'.
shared_scripts { 'config.lua', 'shared/framework.lua' }
server_scripts { 'server/framework.lua', 'server/inventory.lua', 'server/company.lua', 'server/rep.lua', 'server/logs.lua', 'server/identity.lua', 'server/dispatch.lua', 'server/voice.lua', 'server/doors.lua', 'server/events.lua', 'server/exports.lua', 'server/version.lua' }
client_scripts {
    'client/framework.lua', 'client/ui.lua', 'client/notify.lua', 'client/controls.lua', 'client/menu.lua', 'client/interact.lua', 'client/doors.lua',
    'client/vehicles.lua', 'client/appearance.lua', 'client/dispatch.lua', 'client/events.lua', 'client/demo.lua', 'client/exports.lua',
}

ui_page 'web/dist/index.html'

files { 'import.lua', 'assets/dot.png', 'web/dist/**/*' }
