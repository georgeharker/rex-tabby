# rex-tabby

A [Rex](https://www.superlogical.com/rex) plugin with two tab and window actions:

- **New Tab After Current** (`tab_new_after`) opens a new tab directly after the current one,
  instead of at the end, starting in the current pane's working directory.
- **New Window with Session…** (`window_new_pick_session`) lists your sessions, plus New Session,
  and opens the one you pick in a new app window. The window you started from is left alone.

The plugin doesn't bind any keys. Bind them yourself (see [Usage](#usage)).

## Install

### With Amber

With [Amber](https://github.com/rawnly/amber), add the plugin to your `~/.config/rex/init.lua`:

```lua
amber.setup({
  plugins = {
    { "georgeharker/rex-tabby", main = "rex_tabby", version = "^0.1.0" },
  },
})
```

Then run `rex do amber_install` and `rex config reload`.

### Without a plugin manager

Clone the repository and load the module from your `init.lua`:

```sh
git clone https://github.com/georgeharker/rex-tabby.git ~/.local/share/rex/rex-tabby
```

```lua
dofile(os.getenv("HOME") .. "/.local/share/rex/rex-tabby/lua/rex_tabby/init.lua").setup({})
```

## Usage

Run the actions from the command palette, or bind them in your `init.lua`:

```lua
rex.bind("cmd+t", "tab_new_after")
rex.bind("shift+cmd+n", "window_new_pick_session")
```

A key that the app's menu also uses (File → New Window is ⌘N) reaches the menu item first, so
your binding never runs. Either pick another key, or move the menu item's shortcut with macOS:

```sh
defaults write com.superlogical.rex NSUserKeyEquivalents -dict-add "New Window" "@^n"
```

From a shell, `session_id` skips the picker:

```sh
rex -C <app> do window_new_pick_session session_id=<session id>
```

## How New Window with Session works

`window_new_pick_session` needs **Remote Control** on, in the app's Settings under General.

An action can't do this by itself. Actions it queues on the app apply to the window the action ran
in, so opening a window and then selecting a session would switch the *original* window. So after
the picker, the action starts a detached `rex -C <app> do` script. That script opens the window,
waits for it to take focus, and selects the session; from there, queued actions apply to the
focused window. The `rex` it runs is the Rex server's own binary.

The script's output isn't seen by anything, so a failed run appends a timestamped line to the log
(`/tmp/rex-tabby.log` by default). A successful run writes nothing.

## Options

Options are passed to `setup(opts)`, or set as `opts` in the Amber spec.

| Option        | Default                      | Description |
|---------------|------------------------------|-------------|
| `log`         | `/tmp/rex-tabby.log`         | File a failed New Window with Session run appends to. |
| `focus_delay` | `0.5`                        | Seconds to wait for the new window to take focus before selecting the session. |
| `rex`         | the Rex server's own binary  | The `rex` executable to run. |

## License

MIT
