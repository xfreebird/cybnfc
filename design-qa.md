# CybNFC tag workspace

Final result: passed

## Visual checks

The reference was the previous installed app on the Tag detection screen, connected to an NFC-X during another reader operation. The redesign was rendered from the SwiftUI views in a separate macOS app with a simulated reader. Both windows measured 1470 × 923 points and produced 2940 × 1846 pixel captures. The comparison scales each capture to the same width. The old window was inactive. The new window was active, so native selection and title-bar colors differ. [Before and after](docs/reports/tag-workspace/workspace-comparison.jpg)

The first pass clipped the fob at the top of the scanner panel and wrapped its instruction even in a wide window. The revised panel gives the instruction more width and fits the full artwork within its own region. The frequency cards show both bands before the first scan. The connection area names the current reader operation. [Final detector](docs/reports/tag-workspace/detector.jpg)

The first dark-mode capture showed white button text on a pale purple fill. The revision uses a darker fill for primary actions and the selected editor segment. At the narrowest tested window, 940 × 672 points, the tag comparison, step instructions and content editor fit without horizontal scrolling. The focused comparison uses equal crops from 1880 × 1344 pixel screenshots. [Dark-mode control comparison](docs/reports/tag-workspace/dark-controls.jpg)

## Workflow checks

- Navigation retained the detector comparison while the simulated second scan finished on another screen. The door workflow retained its skipped step, and the sticker editor retained entered text.
- A simulated public sticker was inspected in the editor and carried into **Clone NFC sticker**. The flow checked a different sticker, wrote the captured record, and read it back. The source remained available for another destination. [Verified clone with sample content](docs/reports/tag-workspace/clone-verified.jpg)
- A second simulated destination contained “Reception.” Canceling the replacement preserved its content and kept the write count at one. Confirming the replacement copied “Conference room” and verified it with one additional write.
- Native accessibility controls exposed the sidebar destinations, step headings, source and destination actions, and the busy or disabled states. The packaged app displayed a retry action while the USB reader was absent and subsequently showed the connected H00S02 on the clone screen.
- All 42 automated tests passed. The release bundle passed strict code-signature verification. Physical sticker writing was outside this visual and simulated transfer check.
