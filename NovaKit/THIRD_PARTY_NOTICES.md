# Third-party notices

Nova adapts small parts of these open-source projects. The adapted code is rewritten in Swift; each
file names its source in its header.

## HassIL (Home Assistant Intent Language)

- Source: https://github.com/OHF-Voice/hassil (template syntax, `docs/template_syntax.md`)
- Licence: Apache License 2.0
- Used in: `Sources/NovaConversation/LocalCommand.swift` (`Template`: the alternatives `(a|b)` and
  optional `[a]` subset of the template syntax, expanded as `hassil.sample` does)

## jarvis-assistant-vocal

- Source: https://github.com/sosoj92/jarvis-assistant-vocal (`core/registre.py`, `core/confirmation_vocale.py`)
- Licence: MIT, reproduced below
- Used in: `Sources/NovaCore/VoicePermission.swift` (permission tiers, external-content taint,
  strict spoken confirmation), `Sources/NovaActivityMonitor/PermissionShadow.swift`

```
MIT License

Copyright (c) 2026 sosoj92

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
