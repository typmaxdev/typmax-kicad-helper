# Test fixtures: attribution

Every file in this folder is from **pmw3360-pcb** by **siderakb** (<https://github.com/siderakb/pmw3360-pcb>), a
PMW3360 optical-sensor breakout board. It is pinned at commit `cd8874d863a454403262b8525a7f16351b66f0b8`. The project's README puts its KiCad files
(schematics, PCBs, footprints and symbols) under the **CERN Open Hardware Licence Version 2 - Permissive**
(CERN-OHL-P-2.0). The licence text, copied unchanged from the project, is in [LICENSE-CERN-OHL-P](LICENSE-CERN-OHL-P).

| File here | Source at the pinned commit | Licence | Changes |
|---|---|---|---|
| `pmw3360_pcb_ffc.kicad_pcb` | [pmw3360_pcb_ffc/pmw3360_pcb_ffc.kicad_pcb](https://github.com/siderakb/pmw3360-pcb/blob/cd8874d863a454403262b8525a7f16351b66f0b8/pmw3360_pcb_ffc/pmw3360_pcb_ffc.kicad_pcb) | CERN-OHL-P-2.0 | none |
| `pmw3360_pcb_ffc.kicad_sch` | [pmw3360_pcb_ffc/pmw3360_pcb_ffc.kicad_sch](https://github.com/siderakb/pmw3360-pcb/blob/cd8874d863a454403262b8525a7f16351b66f0b8/pmw3360_pcb_ffc/pmw3360_pcb_ffc.kicad_sch) | CERN-OHL-P-2.0 | none |
| `pmw3360_pcb_ffc.kicad_pro` | [pmw3360_pcb_ffc/pmw3360_pcb_ffc.kicad_pro](https://github.com/siderakb/pmw3360-pcb/blob/cd8874d863a454403262b8525a7f16351b66f0b8/pmw3360_pcb_ffc/pmw3360_pcb_ffc.kicad_pro) | CERN-OHL-P-2.0 | none |
| `pmw3360_pcb.pretty/SOT-25-5_Handsoldering.kicad_mod` | [pmw3360_pcb.pretty/SOT-25-5_Handsoldering.kicad_mod](https://github.com/siderakb/pmw3360-pcb/blob/cd8874d863a454403262b8525a7f16351b66f0b8/pmw3360_pcb.pretty/SOT-25-5_Handsoldering.kicad_mod) | CERN-OHL-P-2.0 | none; only this one footprint of the library is kept |
| `LICENSE-CERN-OHL-P` | [LICENSE-CERN-OHL-P](https://github.com/siderakb/pmw3360-pcb/blob/cd8874d863a454403262b8525a7f16351b66f0b8/LICENSE-CERN-OHL-P) | (the licence text) | none |

The board is KiCad 7 format, with 2 copper layers, 20 footprints and 4 zones, and one schematic sheet. `test.sh`
copies these files into a temporary folder and runs kicad-cli over them. It never changes the files here.
