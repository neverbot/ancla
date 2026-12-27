# Diagram examples

A note that exercises diagrams: each kind drawn, and blocks that show as written.

## Flowcharts

```mermaid
flowchart TD
    seed([Seed packet]) --> sow[Sow in trays]
    sow --> check{Sprouted?}
    check -- yes --> pot[(Potting shed)]
    check -- no --> wait((Wait a week))
    wait --> check
    subgraph Café garden
        pot --> bed[/Raised bed/]
        bed --> señal>Señal: water daily]
    end
    señal --> harvest{Über harvest}
```

```mermaid
flowchart LR
    Rain --> Barrel --> Can[Watering can] --> Beds
    Sun -.-> Beds
    Beds ==> Crops
```

## Sequence

```mermaid
sequenceDiagram
    participant G as Gardener
    participant S as Shed
    G->>S: Fetch the rake
    S-->>G: Rake
    G->>G: Rake the leaves
    Note over G,S: Leaves go to the compost
```

## Class

```mermaid
classDiagram
    class Plant {
        +String name
        +int height
        +water() void
    }
    class Tree {
        +int rings
    }
    Plant <|-- Tree
    Plant "1" --> "*" Leaf : grows
```

## State

```mermaid
stateDiagram-v2
    [*] --> Seed
    Seed --> Sprout : rain
    Sprout --> Flower : sun
    Flower --> Seed : autumn
    Flower --> [*]
```

## Entities

```mermaid
erDiagram
    BED ||--o{ PLANT : holds
    PLANT }o--|| VARIETY : "is a"
    BED {
        string name
        int area
    }
```

## Gantt

```mermaid
gantt
    title Spring planting
    dateFormat YYYY-MM-DD
    section Beds
    Dig the beds     :a1, 2026-03-01, 7d
    Add compost      :after a1, 5d
    section Seeds
    Sow tomatoes     :2026-03-10, 10d
    Sow beans        :2026-03-15, 6d
```

## Pie

```mermaid
pie title Beds by crop
    "Tomatoes" : 40
    "Beans" : 25
    "Lettuce" : 20
    "Herbs" : 15
```

## Mindmap

```mermaid
mindmap
  root((Garden))
    Beds
      North
      South
    Tools
      Rake
      Spade
    Seeds
```

## Timeline

```mermaid
timeline
    title A year of the garden
    Spring : Sow : Plant out
    Summer : Water
    Autumn : Harvest : Compost
    Winter : Rest
```

## Git graph

```mermaid
gitGraph
    commit
    branch beds
    checkout beds
    commit
    commit
    checkout main
    merge beds
    commit
```

## Journey

```mermaid
journey
    title Watering day
    section Morning
      Fill the can: 4: Gardener
      Water the beds: 3: Gardener
    section Evening
      Check the soil: 5: Gardener
```

## Shown as written

A flowchart whose arrows lead nowhere:

```mermaid
flowchart TD
    -->
```

A type the renderer does not know:

```mermaid
flowchar TD
    A --> B
```

A chain too long to draw:

```mermaid
flowchart LR
    S1[Seedling bed 1] --> S2[Seedling bed 2] --> S3[Seedling bed 3] --> S4[Seedling bed 4] --> S5[Seedling bed 5] --> S6[Seedling bed 6] --> S7[Seedling bed 7] --> S8[Seedling bed 8] --> S9[Seedling bed 9] --> S10[Seedling bed 10] --> S11[Seedling bed 11] --> S12[Seedling bed 12] --> S13[Seedling bed 13] --> S14[Seedling bed 14] --> S15[Seedling bed 15] --> S16[Seedling bed 16] --> S17[Seedling bed 17] --> S18[Seedling bed 18] --> S19[Seedling bed 19] --> S20[Seedling bed 20] --> S21[Seedling bed 21] --> S22[Seedling bed 22] --> S23[Seedling bed 23] --> S24[Seedling bed 24] --> S25[Seedling bed 25] --> S26[Seedling bed 26] --> S27[Seedling bed 27] --> S28[Seedling bed 28] --> S29[Seedling bed 29] --> S30[Seedling bed 30] --> S31[Seedling bed 31] --> S32[Seedling bed 32] --> S33[Seedling bed 33] --> S34[Seedling bed 34] --> S35[Seedling bed 35] --> S36[Seedling bed 36] --> S37[Seedling bed 37] --> S38[Seedling bed 38] --> S39[Seedling bed 39] --> S40[Seedling bed 40] --> S41[Seedling bed 41] --> S42[Seedling bed 42] --> S43[Seedling bed 43] --> S44[Seedling bed 44] --> S45[Seedling bed 45] --> S46[Seedling bed 46] --> S47[Seedling bed 47] --> S48[Seedling bed 48] --> S49[Seedling bed 49] --> S50[Seedling bed 50] --> S51[Seedling bed 51] --> S52[Seedling bed 52] --> S53[Seedling bed 53] --> S54[Seedling bed 54] --> S55[Seedling bed 55] --> S56[Seedling bed 56] --> S57[Seedling bed 57] --> S58[Seedling bed 58] --> S59[Seedling bed 59] --> S60[Seedling bed 60] --> S61[Seedling bed 61] --> S62[Seedling bed 62] --> S63[Seedling bed 63] --> S64[Seedling bed 64] --> S65[Seedling bed 65] --> S66[Seedling bed 66] --> S67[Seedling bed 67] --> S68[Seedling bed 68] --> S69[Seedling bed 69] --> S70[Seedling bed 70] --> S71[Seedling bed 71] --> S72[Seedling bed 72] --> S73[Seedling bed 73] --> S74[Seedling bed 74] --> S75[Seedling bed 75] --> S76[Seedling bed 76] --> S77[Seedling bed 77] --> S78[Seedling bed 78] --> S79[Seedling bed 79] --> S80[Seedling bed 80] --> S81[Seedling bed 81] --> S82[Seedling bed 82] --> S83[Seedling bed 83] --> S84[Seedling bed 84] --> S85[Seedling bed 85] --> S86[Seedling bed 86] --> S87[Seedling bed 87] --> S88[Seedling bed 88] --> S89[Seedling bed 89] --> S90[Seedling bed 90]
```

A diagram inside a quote:

> ```mermaid
> flowchart LR
>     Quote --> Block
> ```

The end.
