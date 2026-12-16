// Force every WhatsApp Web notification to be silent, so only the tray
// supervisor controls its audio while the window is hidden.
(() => {
  const Orig = window.Notification;
  if (typeof Orig !== 'function') return;

  function SilentNotification(title, options) {
    const opts = Object.assign({}, options || {}, { silent: true });
    return new Orig(title, opts);
  }
  SilentNotification.requestPermission = Orig.requestPermission.bind(Orig);
  Object.defineProperty(SilentNotification, 'permission', {
    get: () => Orig.permission,
  });
  SilentNotification.maxActions = Orig.maxActions;
  window.Notification = SilentNotification;
})();
