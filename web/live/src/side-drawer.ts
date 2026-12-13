export type SideDrawerHost = Readonly<{
  workspace: HTMLElement;
  dialog: HTMLDialogElement;
  toggle: HTMLButtonElement;
  close: HTMLButtonElement;
  narrow: MediaQueryList;
}>;

export type SideDrawer = Readonly<{
  open(): void;
  close(options?: Readonly<{ restoreFocus?: boolean }>): void;
  isOpen(): boolean;
  dispose(): void;
}>;

type DrawerHooks = Readonly<{
  onOpen?: () => void;
  onClose?: () => void;
}>;

/**
 * Coordinates mutually exclusive right-hand workspace drawers (Help, Sounds).
 * Opening one closes any other open drawer in the same group without stealing
 * focus back to its toggle button.
 */
export function createSideDrawerGroup() {
  const members = new Set<SideDrawer>();

  function mount(
    host: SideDrawerHost,
    collapsedClass: string,
    hooks?: DrawerHooks,
  ): SideDrawer {
    function showDialog(): void {
      if (host.narrow.matches) host.dialog.showModal();
      else host.dialog.show();
    }

    function open(): void {
      for (const other of members) {
        if (other !== drawer && other.isOpen()) other.close({ restoreFocus: false });
      }
      host.workspace.classList.remove(collapsedClass);
      host.dialog.inert = false;
      host.toggle.setAttribute("aria-expanded", "true");
      if (!host.dialog.open) {
        showDialog();
        hooks?.onOpen?.();
      }
    }

    function close(options?: Readonly<{ restoreFocus?: boolean }>): void {
      const restoreFocus = options?.restoreFocus ?? true;
      host.workspace.classList.add(collapsedClass);
      host.dialog.inert = true;
      host.toggle.setAttribute("aria-expanded", "false");
      if (host.dialog.open) {
        hooks?.onClose?.();
        host.dialog.close();
        if (restoreFocus) host.toggle.focus();
      }
    }

    const onToggleClick = () => (host.dialog.open ? close() : open());
    const onCloseClick = () => close();
    const onCancel = (event: Event) => {
      // Cancelling a nested file chooser also bubbles a cancel event.
      if (event.target === host.dialog) { event.preventDefault(); close(); }
    };
    const onKeydown = (event: KeyboardEvent) => {
      if (event.key === "Escape") { event.preventDefault(); close(); }
    };
    const onNarrowChange = () => {
      if (!host.dialog.open) return;
      host.dialog.close();
      showDialog();
    };

    host.toggle.addEventListener("click", onToggleClick);
    host.close.addEventListener("click", onCloseClick);
    host.dialog.addEventListener("cancel", onCancel);
    host.dialog.addEventListener("keydown", onKeydown);
    host.narrow.addEventListener("change", onNarrowChange);

    const drawer: SideDrawer = {
      open,
      close,
      isOpen: () => host.dialog.open,
      dispose() {
        members.delete(drawer);
        host.toggle.removeEventListener("click", onToggleClick);
        host.close.removeEventListener("click", onCloseClick);
        host.dialog.removeEventListener("cancel", onCancel);
        host.dialog.removeEventListener("keydown", onKeydown);
        host.narrow.removeEventListener("change", onNarrowChange);
      },
    };
    members.add(drawer);
    return drawer;
  }

  return { mount };
}
