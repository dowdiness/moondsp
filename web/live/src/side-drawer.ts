export type SideDrawerHost = Readonly<{
  workspace: HTMLElement;
  dialog: HTMLDialogElement;
  toggle: HTMLButtonElement;
  close: HTMLButtonElement;
  narrow: MediaQueryList;
}>;

export type SideDrawer = Readonly<{
  setOpen(open: boolean, restoreFocus?: boolean): void;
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
    function setOpen(open: boolean, restoreFocus = true): void {
      if (open) {
        for (const other of members) {
          if (other !== drawer && other.isOpen()) other.setOpen(false, false);
        }
      }
      host.workspace.classList.toggle(collapsedClass, !open);
      host.dialog.inert = !open;
      host.toggle.setAttribute("aria-expanded", String(open));
      if (open && !host.dialog.open) {
        if (host.narrow.matches) host.dialog.showModal();
        else host.dialog.show();
        hooks?.onOpen?.();
      } else if (!open && host.dialog.open) {
        hooks?.onClose?.();
        host.dialog.close();
        if (restoreFocus) host.toggle.focus();
      }
    }

    const onToggleClick = () => setOpen(!host.dialog.open);
    const onCloseClick = () => setOpen(false);
    const onCancel = (event: Event) => { event.preventDefault(); setOpen(false); };
    const onKeydown = (event: KeyboardEvent) => {
      if (event.key === "Escape") { event.preventDefault(); setOpen(false); }
    };
    const onNarrowChange = () => {
      if (!host.dialog.open) return;
      host.dialog.close();
      setOpen(true);
    };

    host.toggle.addEventListener("click", onToggleClick);
    host.close.addEventListener("click", onCloseClick);
    host.dialog.addEventListener("cancel", onCancel);
    host.dialog.addEventListener("keydown", onKeydown);
    host.narrow.addEventListener("change", onNarrowChange);

    const drawer: SideDrawer = {
      setOpen,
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
