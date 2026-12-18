import {inspectPending} from './recovery.js'

chrome.alarms.onAlarm.addListener(alarm=>{
  if(alarm.name==='studioWatch')inspectPending().catch(()=>{})
})
chrome.sidePanel.setPanelBehavior({openPanelOnActionClick:true}).catch(console.error)

// Retain only this browser session's pre-submit IDs while the tab exists.
chrome.tabs.onRemoved.addListener(tabId=>{
  chrome.storage.session.remove('receipt:'+tabId).catch(()=>{})
})
