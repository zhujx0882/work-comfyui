chrome.sidePanel.setPanelBehavior({openPanelOnActionClick:false}).catch(console.error)

// Retain only this browser session's pre-submit IDs while the tab exists.
chrome.tabs.onRemoved.addListener(tabId=>{
  chrome.storage.session.remove('receipt:'+tabId).catch(()=>{})
})
