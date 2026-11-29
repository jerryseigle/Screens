# ProPresenter helpers and macOS features

The two ProPresenter 21.4 installations on this Mac have **42 compiled Mac executables or libraries each**. Both have the same 42 relative paths. Each corresponding pair has the same SHA-256 file digest, and every image contains both an Intel and an Apple silicon version. This count covers regular Mach-O files, the executable format macOS uses. Graphics resources, including one compiled Metal graphics library, are counted separately.

| Where the 42 images reside | Count |
| --- | ---: |
| Main app plus the Network, Snapshots, Workspaces, Privileged, and HelperRunner executables | 6 |
| Spotlight metadata importer | 1 |
| ProCore, ssAPI, Syphon, LetsMove, and Sparkle frameworks | 5 |
| Update tools packaged inside Sparkle | 4 |
| Standalone shared libraries in the Frameworks folder | 26 |

## What these components contribute

| Component | What the inspection establishes | Limit of the finding |
| --- | --- | --- |
| Snapshots | The compiled Apple silicon code contains a thumbnail generator that calls the image renderer. Its diagnostics describe image width, supported formats, and generation failures. A concrete operator-facing use is a small preview image. | The helper name alone would be misleading evidence for service backups, a rollback history, or a recording feature. Which preview surfaces use this helper was not exercised. |
| Workspaces | The helper contains operations for opening a local workspace and reconciling workspace contents. A workspace groups the material a church works with. Renewed Vision documents selecting and duplicating one locally. This build also contains cloud collaboration, download, and conversion language. [Local workspace guide](https://support.renewedvision.com/hc/en-us/articles/45416857033363-How-to-Prevent-ProPresenter-Files-from-Syncing-to-Cloud-Services) | Renewed Vision identifies version **22** as the rollout for its Cloud workflow. Treat cloud controls in 21.4 as evidence of packaged development, pending separate verification on that version. [Cloud guide](https://support.renewedvision.com/hc/en-us/articles/55701696829715-Getting-Started-With-Cloud-in-ProPresenter) |
| Spotlight importer | Spotlight is the Mac’s system search. The shipped importer registers ProPresenter’s presentation file type and contains a compiled presentation parser. Its schema declares 11 searchable/displayable fields covering title, creator, authors, publishers, copyright, rights, version, comment, page count, document text, and date last played. | Each document supplies its own metadata. This inspection did not force an index rebuild or search a church library. |
| Network | The helper contains descriptions of audience and stage screens, stage layouts, and the ProPresenter control interface. The vendor documents control from another device on the same local network. [Remote control guide](https://support.renewedvision.com/hc/en-us/articles/6024791423763-Connecting-to-ProPresenter-Control) | The packaged descriptions establish feature intent. A connection to a second device, latency, and behavior after disconnecting need a live test. |
| ssAPI and Syphon | The ssAPI graphics framework contains rendering effects, transitions, identification graphics for output layers, and references to Blackmagic, NDI, and Syphon. Syphon lets Mac applications exchange video frames. Its compiled frame-publishing method references a renderer and texture. | An included graphics effect can serve several commands. Hardware compatibility, sustained frame rate, and the availability of individual effects in the operator interface need separate verification. |
| Remaining utilities and libraries | The package includes update and installation tools, a general helper runner, and libraries for tasks such as decoding media, converting audio, scaling video, and handling text. The Privileged helper is included in the file census. | Utility and library names do not establish separately selectable church presentation features or guarantee that every format supported by a library works through the app. |

## How to interpret the compiled checks

I compared both installed bundles and inspected the file-type registration, Spotlight field schema, named program routines, relevant feature labels, and packaged graphics resources. I also decoded selected Apple silicon machine instructions in the thumbnail generation, presentation parsing, and Syphon frame-publishing routines to confirm executable code behind those names. The feature descriptions above combine that narrow check with metadata or vendor guides. They describe shipped components and distinguish them from behavior that requires a running system.
