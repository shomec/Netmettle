# Netmettle

**Neural network training, testing and simulation.** Strength of each neural network model under pressure.

A native macOS app in which four small neural networks each drive a car across a live 3D town, from A to B, choosing their own route around traffic, closures and hazards that you add as they go. It then tests them on road situations and language too. Set how much storage and memory the "device" has, and see which network wins under each condition.

Everything runs on local Mac machine. There are no downloaded models, datasets or third-party packages: the networks start from random weights and train in the app, in about a minute for all four tasks on the default device.

<a href="docs/road-tests.mp4"><img src="docs/road-tests.gif" width="100%" alt="Demo: four cars, each driven by a different neural network, take eight road tests: parked car, person crossing, turn left, turn right, road closed, red light, yellow light and green light. It ends on the results table."></a>

*All eight road tests in 60 seconds, without sound and sped up. Click the picture for the [sharper video](docs/road-tests.mp4).*

**[Download Netmettle.dmg](../../releases/latest/download/Netmettle.dmg)**, free for macOS 14 or later, then follow the [install steps](#install).

**Contents:** [What this app is for](#what-this-app-is-for) · [Install](#install) · [Build from source](#build-from-source) · [Run](#run) · [Train and retrain](#train-and-retrain) · [Test the scenarios](#test-the-scenarios) · [Test from the command line](#test-from-the-command-line) · [Troubleshooting](#troubleshooting) · [The four networks](#the-four-networks) · [How the comparison works](#how-the-comparison-works) · [How it is kept fair](#how-it-is-kept-fair) · [Technologies used](#technologies-used) · [License](#license)

## What this app is for

### The question

Small devices such as robots, sensors and toys often have only a few kilobytes to hold a neural network. Which kind of network makes the best use of that space?

Netmettle lets you find out by watching. It gives four well-known designs the same tight limits, the same lessons and the same tests, then puts each one in charge of a car:

- **GRU** and **LSTM**, two recurrent networks, which read one moment at a time and carry a memory forward
- **CNN**, a convolutional network, which looks for patterns across a short stretch of recent readings
- **Transformer**, which uses attention to weigh recent readings against each other

All four learn by backpropagation. Each is made as large as the device allows, so a design that needs more room has to be smaller.

### What it demonstrates

| What you can see | Where |
|---|---|
| Networks learning to drive from random weights, by copying a rule-based teacher | **Train networks** |
| Each network choosing a route from A to B, for the shortest time or distance, and choosing again when a road closes | **Navigate** |
| How each one copes with a surprise, such as a person running out, that you add while it drives | **Navigate** and **Road tests** |
| Traffic lights, turns, diversions, parked cars and people crossing, with a success rate for each network | **Road tests** |
| The same four designs understanding typed commands such as "stop the car" | **Language** |
| What changes when storage, memory or weight precision is cut | **Device limits**, then **Train networks** |
| Which network wins each condition, and when it is too close to call | **Results** |

### What to expect

There is no fixed winner. On the default device the four are usually close, and the leader can change with the condition, the device size and even the training run. The differences are clearest with sudden hazards and on the smallest devices, where some designs do not fit at all. [How it is kept fair](#how-it-is-kept-fair) explains how the comparison is set up and where to be cautious.

### What it is not

Netmettle is a demonstration and a place to experiment, not self-driving software. The town, the physics and the sensors are simplified, and the networks are tiny. The results describe these small networks on these tasks, not GRUs, LSTMs, CNNs or transformers in general.

New here? [Install](#install) the app, let it train, then try [Trips from A to B](#trips-from-a-to-b).

## Install

To use the app without building it, you need `Netmettle.dmg` and macOS 14 or later, on Apple silicon or Intel.

1. Download [Netmettle.dmg](../../releases/latest/download/Netmettle.dmg). Older versions are on the [releases page](../../releases).
2. Double-click `Netmettle.dmg`.
3. Drag **Netmettle** onto the **Applications** folder.
4. Open **Netmettle** from Applications. The first time, macOS will say it cannot check the app, because it is not registered with Apple. Click **Done**, not **Move to Trash**.
5. Open **System Settings**, then **Privacy & Security**. Scroll down to the message about Netmettle and click **Open Anyway**. You only need to do this once.

On macOS 14 you can instead Control-click the app, choose **Open**, then click **Open**. These steps are also in the disk image. To remove the app, drag it from Applications to the Trash.

## Build from source

This section is for the author, and for anyone the author has given written permission to. The [license](#license) lets everyone else read the source but not download or build it. To use Netmettle, [install the app](#install) instead.

You need macOS 14 or later and Apple's Command Line Tools. Full Xcode is not required.

1. Install the Command Line Tools, if you don't have them:

   ```bash
   xcode-select --install
   ```

2. Open Terminal in the project folder (the one containing this README).

3. Build the app:

   ```bash
   ./scripts/build-app.sh
   ```

   It makes three things:

   | File | What it is |
   |---|---|
   | `dist/Netmettle.app` | The app, for Apple silicon and Intel Macs |
   | `dist/Netmettle.dmg` | The disk image to give to other people |
   | `.build/release/neurobench` | The command-line tool, for this Mac |

While working on the code, this quicker version skips the disk image and builds the app for this Mac's processor only. It leaves any earlier disk image as it was:

```bash
./scripts/build-app.sh --app-only
```

### Film the demo again

This makes the two files in `docs`: `road-tests.mp4`, and `road-tests.gif`, the copy that plays by itself at the top of this page.

```bash
./scripts/make-demo.sh
```

It takes about four minutes and needs macOS 15 or later. The app opens in front of your other windows, trains, runs each road test once and closes. Only its own window is recorded. The first time, macOS may ask you to allow **Screen Recording** for Terminal.

### Share the disk image

Send people `dist/Netmettle.dmg`, or upload it where they can download it. Its version number is set by `version` in `scripts/build-app.sh`.

As built, downloaders see the warning described in [Install](#install). To remove it, you need a paid Apple Developer account:

1. Install a **Developer ID Application** certificate from that account.
2. Save your Apple sign-in once. It asks for your details and keeps them in your keychain:

   ```bash
   DEVELOPER_DIR=/Library/Developer/CommandLineTools xcrun notarytool store-credentials netmettle
   ```

3. Build with your certificate's name. The script then signs the app, sends the disk image to Apple to be checked, and attaches the approval:

   ```bash
   SIGN_ID="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=netmettle ./scripts/build-app.sh
   ```

## Run

```bash
open dist/Netmettle.app
```

You can also double-click it in Finder. If it is already open after a rebuild, quit it with ⌘Q first, or you will still see the old version.

Training starts by itself when the app opens. Until it finishes, a teacher car drives. Then the four networks take over.

| Page | Shortcut | What it is for |
|---|---|---|
| Navigate | ⌘1 | Send the four cars from A to B and add hazards on the way |
| Road tests | ⌘2 | Watch junction scenarios and see success rates |
| Language | ⌘3 | Check how each network understands a typed command |
| Results | ⌘4 | Compare all scores, and compare device sizes |

## Train and retrain

### How to train

1. Under **Device limits** in the sidebar, pick a **Device**, or set **Storage for weights** and **Working memory** yourself.
2. Choose a **Weight precision**: 32, 8 or 4 bits. Lower precision fits a larger network in the same storage, but rounds its weights more.
3. Choose **Training runs to average**. Use **1, quick** to explore and **3, steadier** before drawing conclusions. Three runs take about three times as long, and larger devices take several minutes.
4. Click **Train networks** or press ⌘R. This trains all four networks on driving, route choice, road tests and language, in that order, then sends them on the planned trips shown in Results.
5. Watch the progress bar in the sidebar. The right-hand column shows each network's error, which should fall.

To cancel, click **Stop** or press ⌘. (Command and full stop). Tasks that had already finished keep their new results; the rest keep their previous ones.

| Device | Storage / memory |
|---|---|
| Sensor node | 3 KB / 1 KB |
| Microcontroller (default) | 8 KB / 3 KB |
| Controller board | 16 KB / 5 KB |
| Edge module | 32 KB / 8 KB |
| Roomy | 128 KB / 32 KB |

### When to retrain

| Situation | Retrain? |
|---|---|
| You opened the app | No, it trains automatically. Trained networks are not saved when you quit |
| You changed storage, memory, precision or the number of runs | **Yes.** The sidebar says "Settings changed. Train again to apply them." Until then you see the old networks |
| You pressed Stop, or a page says to train the networks | **Yes** |
| A result says "Provisional" | **Yes**, with **3, steadier** selected |
| You changed A, B, the weather, scenario or camera, typed a command, or added a hazard | No |
| You changed the source code | Rebuild, quit and reopen. The app then trains again |

Retraining with the same settings starts from the same random numbers, so expect the same scores. It does not continue from the previous networks, so pressing the button repeatedly will not improve them. To change the outcome, change the device limits, precision or number of runs.

With three runs, scores are averaged over all three, but the cars on screen use the networks from the first.

## Test the scenarios

Wait for training to finish before you start.

### Trips from A to B

1. Open **Navigate**. Choose a starting point **A** and a destination **B** at the top, or click a place on the map and choose **Start here** or **Go here**.
2. Choose how to win: **Shortest time** or **Shortest distance**.
3. Click **Start trip**, or press ⇧⌘R. Cars leave three seconds apart and each has its own clock, so leaving later is no disadvantage.
4. Add hazards while they drive (see below).
5. Watch the scoreboard. Click a network's name to follow its car. The map shows each car's planned route in its colour, and **Routes at the start** lists the choices, with their distances, estimated times and which networks picked them.
6. When every car has finished, the winner appears at the top.

The best car is the one with the shortest time or distance **among those that arrived without a crash**. If two cars drove the same roads, the distances match to within a few metres, so time decides. If every car crashed, nobody wins.

Main roads are drawn thicker and allow 34 mph; side streets allow 23 mph. So the quickest route is often not the shortest. With the trip shown when the app opens, the quickest route is about 11% longer than the shortest.

#### Add hazards on the way

There are two ways to add one:

- **Click a button** under **Add to the road ahead**. Broken-down cars, people and crates appear just in front of every car. Everything else goes on the next suitable road ahead of the car you are following.
- **Click any road on the map** and tick what you want there. Untick it to remove it. **Clear all** removes everything.

The **Hazards** menu has the same buttons, with shortcuts from ⌥⌘1 to ⌥⌘8, and ⌥⌘0 for a surprise.

| Hazard | What it does | What a good network does |
|---|---|---|
| Heavy traffic | Crawling vehicles, and a 13 mph limit | Shortest time: goes another way if that is quicker. Shortest distance: drives through, overtaking safely |
| Road closure, Landslide | Blocks the road | Takes another route at the next junction. If it is already on that road, it stops, turns round and finds another way |
| Icy road | A third of normal grip, and a lower speed limit | Avoids it if another way is quicker, and otherwise keeps control |
| Toll | Cars must stop for 3 seconds and pay $2 | Weighs the wait against a detour. Driving through without paying adds 10 seconds |
| Broken-down car, Fallen crates | Blocks the lane just ahead | Steers around without touching it |
| Person running out | Runs across just ahead | Brakes and lets them cross |
| Night | Poor lighting: sensors see 20 m, not 40 m | Slows down enough to react |

The weather menu beside **Night** also has rain, fog, snow, wind, sensor blackouts and a night storm that the networks never saw in training. You can change it during a trip.

The app will not let you block the last way through to B.

To find out what each network does, try these:

1. **A closure on the way.** Start a trip and click **Road closure**. Cars still waiting at A, and those with a junction still ahead, should say "Changed route".
2. **A closure right in front.** Click the road a car is on, just ahead of it, and tick **Road closure**. It should stop, turn round and still arrive.
3. **Time against distance.** Click **Heavy traffic** on a **Shortest time** trip, then try it on a **Shortest distance** trip. Cars aiming for distance should stay on the shortest route. Cars aiming for time change only if a detour is quicker, so a car that has just passed the turning may rightly sit out the jam.
4. **Everything at once.** Turn on **Night** and add several hazards.

#### Compare networks over many trips

One trip is too few to judge by. Open **Results**, then **Trips**. After every training, each network drives the same 160 planned trips, 20 of each of eight kinds, in towns that no network has seen.

Averages over ten training runs on the default device, where 100 matches the teacher and a trip with a crash scores 0:

| Kind of trip | GRU | LSTM | CNN | Transformer |
|---|---|---|---|---|
| Clear run | 100 | 100 | 100 | 98 |
| Heavy traffic | 100 | 100 | 100 | 99 |
| Closures and landslides | 100 | 100 | 100 | 97 |
| Icy roads | 100 | 100 | 100 | 98 |
| Sudden hazards | 75 | 88 | 82 | 88 |
| Tolls | 100 | 100 | 100 | 98 |
| Night | 101 | 101 | 103 | 102 |
| Everything at night | 85 | 89 | 80 | 85 |
| **Trips without a crash, of 160** | **152** | **155** | **152** | **153** |

So the networks are close. Most of what separates them is sudden hazards, and which one leads changes from one training run to the next. The transformer varies most: its worst run managed 134 clean trips and its best 159.

**Trips you ran** counts the trips you watched: how many each network finished, finished cleanly, and won.

#### Which parts are the network's own work

- **Choosing the route.** The satnav suggests up to seven routes, including tempting ones that are blocked or jammed. Each network has a second, separate network that estimates the cost of every route from its list of roads, and the car takes the lowest. No shortest-path search tells it the answer.
- **Driving.** The driving network steers and controls the speed from its sensors, and obeys the speed limit, toll and stop instructions sent by the map.
- **Not the network's work.** All cars hear about hazards on the map at the same moment. The sensors measure to the edges of the chosen route, so the side roads look closed off, as if by a satnav. Turning round at a blocked road is a fixed five-second manoeuvre, the same for every car. Cars do not collide with each other.

### Road scenarios

1. Open **Road tests** and click a scenario. All four cars face the same situation, each in its own view.
2. Watch for the green **Passed** label or a red one giving the reason for failure.
3. Let it run. A new variation starts a few seconds after every car finishes, or click **Next attempt** in the toolbar.
4. Compare the two figures under the views. The large percentage is the measured success rate, from 40 attempts per training run. **Watched here** counts only the attempts you have seen.
5. Open **Results**, then **Road tests**, to see every scenario together and why attempts failed.

| Scenario | To pass, the car must | Typical failure |
|---|---|---|
| Parked car | Steer around it and carry on through the junction | Hit the parked car |
| Person crossing | Let them cross, then carry on | Hit the person |
| Turn left, Turn right | Leave the junction by the road it was told to take | Went the wrong way, Left the road |
| Road closed | Follow the diversion sign | Hit the barrier, Went the wrong way |
| Red light | Stop before the line, then go on green | Crossed on red |
| Yellow light | Slow to 65% of its speed or less, and never cross on red | Crossed on red, Did not slow for yellow |
| Green light | Go through without stopping | Stopped at a green light |

In every scenario, an attempt also fails if the car touches anything, leaves the road or takes longer than 40 seconds.

### Sudden hazards

You can also put a hazard in front of the cars on **Road tests**, at any moment. The same three hazards on **Navigate** work the same way.

1. While the cars are moving, click a button next to **Add a hazard**: **Broken-down car**, **Person running out**, **Fallen crates**, or **Surprise** for a random one. The **Hazards** menu does the same.
2. Watch each car react. Every car gets its own hazard, marked with a ring in its colour. On Navigate, hazards belonging to cars you are not following look faint.
3. Read the outcome beside each car, such as "Avoided the crates by 0.5 m, slowest 11 mph" or "Hit the person".
4. Keep adding hazards. **Hazards handled** counts each network's successes until you train again.

| Outcome | Meaning |
|---|---|
| Avoided | The car got past without touching anything |
| Hit | The car touched the hazard |
| Crashed avoiding | It missed the hazard but left the road or hit something else |
| Stuck behind | It stopped safely but never got past |

- **It is a fair test.** The hazard appears at the distance that car needs to react and stop from its speed, and from the same side for every car. The teacher handles all of them.
- **The networks train for this, but not on these hazards.** Many of their training drives include sudden hazards. The standard test uses different roads, attempts and hazards.
- **A hazard can wait.** "Coming up" means the car is stopped, recovering, or has no clear road just ahead. On Road tests the hazard may carry over to the next attempt.
- **Other scores are not affected.** Attempts with a hazard do not count towards "Watched here".

To see the figures, open **Results** and choose **Driving** or **Road tests**. The **Sudden hazards** panel has two parts:

- **Hazards you added** counts every live hazard since the last training: how many each network avoided by type, how the others ended, and the average closest gap and lowest speed when it got past.
- **Standard hazard test** puts the same planned hazards, about 60 of each kind, in front of every network. Click **Run test**. Use this one to compare networks, because a few live hazards are too few to be fair. Training again clears both.

Hazards handled by one training run on the default device, over about 60 hazards of each kind:

| | GRU | LSTM | CNN | Transformer |
|---|---|---|---|---|
| Driving: broken-down car | 67% | 68% | 80% | 75% |
| Driving: person running out | 58% | 52% | 63% | 68% |
| Driving: fallen crates | 63% | 73% | 73% | 72% |
| Road tests: broken-down car | 100% | 100% | 100% | 100% |
| Road tests: person running out | 87% | 90% | 92% | 100% |
| Road tests: fallen crates | 100% | 100% | 100% | 100% |

Driving is harder because the cars go faster and must also cope with rain and darkness.

### Commands

1. Open **Language** and type a command, or click one of the **Try** buttons.
2. Compare what each network understood and how sure it is. The page points out words it does not know.
3. Type the same command at the bottom of **Navigate** or **Road tests** and see whether each car obeys. Each one follows its own network, so a car that mishears does the wrong thing.

| Try typing | Where | Expected |
|---|---|---|
| `stop the car` | Navigate | The car stops. Type `start driving` to move off again |
| `do not go left go right` | Navigate | The car moves to the right of the road |
| `do not speed up stop the car` | Navigate | The car stops. A network that only spots "speed up" gets this wrong |
| `turn left at the intersection` | Road tests | The car turns left at the junction |
| `what time is it` | Language | "Not a command" |

On **Navigate**, left and right shift the car's position on the road; they do not change its route. On **Road tests**, they turn it at the junction, and any other command means straight on.

### The effect of limited space and memory

1. Note the scores for the default device.
2. Choose **Sensor node**, click **Train networks**, and compare. At 8 bits, only the GRU and LSTM fit the driving and road tasks, so only their cars appear.
3. Choose **Roomy** and train again. The transformer grows to two layers and about seven times as many weights.
4. To do this in one go, open **Results**, pick a task and click **Compare five devices**. It trains and scores that task at every device size and draws a chart. The cars on the other pages keep their current networks.

## Test from the command line

Build first, then check that the training maths and the test scenarios are sound:

```bash
.build/release/neurobench check
```

It should end with `PASS`. It compares backpropagation with numerically measured gradients, checks that every network gives the same answer inside the working memory it is charged for, and confirms that the teacher passes at least 39 of 40 attempts at every road test and drives at least 19 of 20 trips of each kind without a crash. It also confirms that a careless driver, which ignores hazards, passes no more than 8, except on green, where carrying on is correct.

To train and score one task without opening the app, give the storage in KB, memory in KB, bits and number of runs:

```bash
.build/release/neurobench road 8 3 8 3
```

Use `drive`, `route`, `road` or `language`. Always give the limits: without them the tool assumes 32 KB and 8 KB, not the app's default. Each row shows one scenario, with a score for GRU, LSTM, CNN and transformer, then the winner.

To measure how each network handles sudden hazards on a device, give the storage, memory and bits:

```bash
.build/release/neurobench hazard 8 3 8
```

To train driving and route choice, then send every network on the 160 planned trips, give the storage, memory, bits and number of training runs:

```bash
.build/release/neurobench trip 8 3 8 1
```

To run the visual self-test, which clicks through every page and saves pictures of each scenario, hazard and weather:

```bash
NETMETTLE_SNAPSHOTS="$PWD/snapshots" dist/Netmettle.app/Contents/MacOS/Netmettle
```

It opens its own window, takes a few minutes and quits when done. In pictures of the whole window the 3D area is blank; the separate scene pictures show it.

## Troubleshooting

| Problem | What to do |
|---|---|
| Building mentions the Xcode licence, or a missing SwiftUI macro plugin | Use `./scripts/build-app.sh`, which builds with the Command Line Tools. For your own `swift` commands, first run `export DEVELOPER_DIR=/Library/Developer/CommandLineTools` |
| macOS says it cannot check Netmettle, or that it was not opened | Follow steps 3 and 4 of [Install](#install) |
| A change does not appear after rebuilding | Quit the app with ⌘Q and open it again |
| "Does not fit" beside a network | Its smallest version is too big for the device. Raise storage or memory, then retrain |
| The command box is greyed out | Wait for training to finish. If it stays grey, no language network fits: raise the limits and retrain |
| Device limits are greyed out | Training is running. Wait or click **Stop** |
| Scores differ from someone else's | Check that the device, precision and number of runs match |

## The four networks

All four are written from scratch in Swift, in `Sources/NeuroCore/Models.swift`. The automatic differentiation that performs backpropagation is in `Tensor.swift`, and training is in `Training.swift`. No existing models are used. Apple's Accelerate library does the matrix multiplication.

| | GRU | LSTM | CNN | Transformer |
|---|---|---|---|---|
| Type | Recurrent | Recurrent | Convolutional | Attention |
| Keeps between readings | One state vector | A state vector and a memory cell | The last 16 readings | The last 16 readings |
| Layers | 1 | 1 | 2 | 1 or 2 |
| Possible widths | 4 to 64, in steps of 2 | 4 to 64, in steps of 2 | 4 to 64, in steps of 2 | 4 to 48, in steps of 4 |
| Usually limited by | Storage | Storage | Storage | Storage with one layer, memory with two |

### What goes in and out

| Task | Input | Output |
|---|---|---|
| Driving | 21 numbers per reading: 11 range beams, speed, turn rate, grip estimate, target lane, target speed, and five from a camera: whether something is ahead, its distance (coarse and fine), its position across the road, and whether it is a person | Steering and throttle |
| Road tests | 26 numbers per reading: 11 range beams, speed, turn rate, the instruction and distance to the junction, the light's colour and distance, the pedestrian's position, and the diversion sign | Steering and throttle |
| Route choice | Up to 12 roads, each with 10 numbers: a marker that a road is there, its length, whether it is a main road, the turn onto it, whether it has traffic, ice, a toll, a block or a sudden hazard, and what the trip should minimise | The cost of the whole route |
| Language | Up to 14 words, each turned into a learned vector | A score for each of eight meanings |

The cars take a reading ten times a second, so 16 readings cover 1.6 seconds. Each task trains its own copy of every network.

### GRU (gated recurrent unit)

The GRU reads one sample at a time and folds it into a single state vector. Two gates control that state:

- The **update gate** decides how much of the old state to replace.
- The **reset gate** decides how much of the old state to use when working out the replacement.

```text
z  = sigmoid(x·Wz + h·Uz + bz)          update gate
r  = sigmoid(x·Wr + h·Ur + br)          reset gate
c  = tanh(x·Wc + (r * h)·Uc + bc)       candidate state
h' = (1 - z) * h + z * c                new state
```

The update gate starts mostly closed (bias -1), so an untrained GRU leans towards remembering. A final linear layer turns the state into the output.

- **Strengths:** it never stores past readings, so it needs very little memory, and it can remember further back than 1.6 seconds. It fits every preset device.
- **Weaknesses:** everything it knows must fit in one vector, and it must process samples in order.

### LSTM (long short-term memory)

The LSTM also reads one sample at a time, but keeps two vectors: a hidden state it acts on, and a separate memory cell for longer storage. Three gates control them:

- The **input gate** decides what to write to memory.
- The **forget gate** decides what to keep.
- The **output gate** decides what to reveal.

```text
i  = sigmoid(x·Wi + h·Ui + bi)          input gate
f  = sigmoid(x·Wf + h·Uf + bf)          forget gate
o  = sigmoid(x·Wo + h·Uo + bo)          output gate
c  = tanh(x·Wc + h·Uc + bc)             candidate
m' = f * m + i * c                      memory cell
h' = o * tanh(m')                       hidden state
```

The forget gate starts mostly open (bias 1), so memory is kept until training says otherwise.

- **Strengths:** a dedicated memory cell, with the same low memory use as the GRU.
- **Weaknesses:** four sets of weights where the GRU has three, so it ends up narrower in the same storage: 28 units against 36 for road tests on the default device.

### CNN (convolutional network)

The CNN looks at the last 16 readings at once and slides small filters along time. Each filter covers three neighbouring steps and never looks ahead.

- **Driving, route choice and road tests:** two layers, each moving two steps at a time, shrink the 16 readings (or 12 roads) to a quarter. The final layer reads all that remain, so it still knows when things happened.
- **Language:** two layers move one word at a time, so each output sees up to five words in a row. The strongest response anywhere in the sentence is kept.
- Both layers use ReLU activation.

- **Strengths:** a simple structure that is good at short patterns, such as a gap closing quickly.
- **Weaknesses:** it must store the whole window, so for driving it uses about three times the memory of the GRU on the default device. It forgets anything older than 1.6 seconds, and in language it cannot directly link words that are far apart.

### Transformer

The transformer also looks at the last 16 readings, but lets every reading compare itself with every other through self-attention, whatever the distance between them.

- Each reading becomes a vector, and a fixed sine and cosine pattern marks its position in time.
- Each layer has self-attention followed by a small two-step network, twice as wide, with ReLU. Both parts start with layer normalisation and add their result to the running value.
- It has one attention head at width 4, and two from width 8 up.
- The output is read from the newest position.
- It uses two layers if they fit at width 16 or more. Otherwise it uses one.

- **Strengths:** it can link any two moments directly. With one layer it needs no more memory than the CNN, because the output comes from the newest position alone and the other readings can be added in one at a time.
- **Weaknesses:** with two layers it needs the most memory, because the first layer must keep two vectors for every reading. At larger sizes it also does by far the most arithmetic: about 25 times the GRU's on the roomiest device.

### How large each one gets

These are the sizes built for **Road tests** at 8 bits. Sizes for the other tasks differ slightly; the right-hand column in the app shows them.

| Device | GRU | LSTM | CNN | Transformer |
|---|---|---|---|---|
| Sensor node, 3 / 1 KB | 16 wide, 2,098 weights | 14 wide, 2,326 | Does not fit | Does not fit |
| Microcontroller, 8 / 3 KB | 36 wide, 6,878 | 28 wide, 6,218 | 36 wide, 7,058 | 1 layer, 24 wide, 5,498 |
| Controller board, 16 / 5 KB | 56 wide, 14,058 | 46 wide, 13,526 | 58 wide, 15,198 | 2 layers, 20 wide, 7,282 |
| Edge module, 32 / 8 KB | 64 wide, 17,602 | 64 wide, 23,426 | 64 wide, 17,922 | 2 layers, 40 wide, 27,362 |
| Roomy, 128 / 32 KB | 64 wide, 17,602 | 64 wide, 23,426 | 64 wide, 17,922 | 2 layers, 48 wide, 38,978 |

What that costs on the default device:

| | GRU | LSTM | CNN | Transformer |
|---|---|---|---|---|
| Storage used, of 8,192 bytes | 8,080 | 7,464 | 7,576 | 6,928 |
| Memory used, of 3,072 bytes | 544 | 448 | 2,104 | 2,072 |
| Multiplications per decision | 6,768 | 6,104 | 38,304 | 32,688 |

### How they are trained

| Setting | Driving | Route choice | Road tests | Language |
|---|---|---|---|---|
| Training steps | 10,800 | 3,000 | 9,000 | 1,200 |
| Corrections per step | 256 | 96 | 256 | 48 |
| Learns by | Copying the teacher | Routes with known costs | Copying the teacher | Labelled sentences |
| Error measure | Mean squared error | Mean squared error | Mean squared error | Cross-entropy |

- **Optimiser:** Adam, with the overall gradient size capped at 1.
- **Learning rate:** chosen by the search described in [How it is kept fair](#how-it-is-kept-fair). It rises over the first 40 steps, then falls smoothly to 5%.

  | | GRU | LSTM | CNN | Transformer |
  |---|---|---|---|---|
  | Driving | 0.008 | 0.008 | 0.004 | 0.004 |
  | Route choice | 0.032 | 0.032 | 0.016 | 0.008 |
  | Road tests | 0.004 | 0.016 | 0.004 | 0.004 |
  | Language | 0.002 | 0.004 | 0.004 | 0.004 |

- **Starting point:** random weights from a fixed seed. Each training run uses a different seed.
- **After training:** weights are rounded to the chosen precision, and only then tested.

## The four tasks

- **Driving.** Steering and speed, used for every trip on Navigate and scored separately on open roads in nine conditions, from a clear day to a night storm the networks never saw in training. Each network reads 11 range beams plus speed, turn rate, a noisy grip estimate, its current goal and a camera reading of the nearest object ahead, and outputs steering and throttle.
- **Route choice.** Given up to seven routes, estimate what each would cost in time or distance, and take the lowest. Scored on 1,200 choices in towns not used in training, where a choice counts if it is within 2% of the best.
- **Road tests.** A junction with traffic lights, watched in four live views at once. Eight tests: go around a parked car, let a person cross, turn left, turn right, follow a diversion when the road is closed, stop on red, slow down on yellow, and go on green. Each network makes 40 attempts at every test, and the page shows its success rate. Results also lists why attempts failed. You can type a direction, and each car follows what its own language network heard.
- **Language.** An invented command language of about 100 words. Commands typed on the Navigate page go through each car's own language network, so a car that mishears will do the wrong thing.

## How the comparison works

1. Each network is made as wide as the storage and memory limits allow, up to 64 units (48 for the transformer).
2. All get the same examples, the same number of training steps and the same corrections. Driving networks copy a teacher that can see the true state, then drive alone twice and learn from the teacher's corrections. Their drives cover open circuits, circuits with sudden hazards, and 96 trips across practice towns with traffic, ice, tolls, closures and hazards. For route choice, they learn from the same 3,600 questions in 60 other towns. When the teacher stops, it holds the brake.
3. Weights are rounded to 32, 8 or 4 bits, then tested on trips, roads, route choices, road-test attempts and sentences that are the same for every network.
4. A network wins only if its lead is at least twice the standard error across those tests. Otherwise the result is "too close to call".

## How it is kept fair

| Question | What every network gets |
|---|---|
| What is it trained on? | The same examples, plus a copy of its own driving corrected by the teacher |
| How many hazards does it meet? | The same number of drives with sudden hazards and of trips across town, with the same chances of each event |
| Which town is on screen? | One that no network was trained, tuned or scored in |
| How much is it corrected? | Each step uses 32 stretches of driving and corrects the network at 8 moments in each, so 256 corrections, on the same moments for all four |
| What can it see? | At least the last 16 readings before each correction. A new drive starts as if its first reading had already lasted 16 readings, in training and in tests |
| Does it practise as it will be used? | The CNN and transformer always see a full window. The GRU and LSTM first run through 128 earlier readings, uncorrected, because on a drive their state builds up over hundreds |
| How is its memory counted? | The least that still gives exactly the same answer. `neurobench check` proves it by running each network inside a block of memory of that size |
| How is its learning rate chosen? | The same search: the same rates, device sizes and three random starts. Road tests use two device sizes and count ordinary driving and hazards equally; Driving does the same but counts practice trips as half of the hazard score, and uses four random starts; Route choice uses two sizes and Language five. The rate with the best average wins |
| What is that search scored on? | Practice roads, road-test attempts, hazards and phrases that are never used for the scores in the app |
| How long does it train? | The same number of steps for all four. Driving was lengthened after looking at trip results, as explained below |

These choices matter. With a training set-up that favoured some networks over others, the transformer passed about a fifth of road tests on the default device. Now all four average about 94% or more over ten training runs, and most differences are too close to call.

One caution about Driving. Its first settings gave the transformer slightly fewer clean trips than the others: 146 of 160, against 150 to 153. After seeing that, practice trips were added to the search for all four networks, which changed the LSTM and transformer rates, and training was made half as long again for all four. The trip tests showed that longer training helped, so trip scores are not a completely untouched test of these settings.

Average score over all conditions, from three training runs at 8 bits. These do not include hazards:

| Device | Task | GRU | LSTM | CNN | Transformer |
|---|---|---|---|---|---|
| Sensor node | Driving | 99 | 97 | No fit | No fit |
| | Route choice | 100 | 100 | 99 | 99 |
| | Road tests | 91 | 97 | No fit | No fit |
| | Language | 93 | 97 | 93 | 86 |
| Microcontroller (default) | Driving | 98 | 98 | 97 | 96 |
| | Route choice | 100 | 100 | 99 | 100 |
| | Road tests | 99 | 100 | 90 | 98 |
| | Language | 96 | 97 | 96 | 96 |
| Roomy | Driving | 99 | 99 | 98 | 100 |
| | Route choice | 100 | 100 | 99 | 100 |
| | Road tests | 98 | 100 | 100 | 99 |
| | Language | 97 | 97 | 97 | 98 |

Three runs can still mislead. Over ten runs on the default device, Road tests average 99, 99, 94 and 99. The CNN varies most: some of its training runs stop at a red light, then creep over the line.

To repeat the search, which takes a while:

```bash
QUICK=1 .build/release/neurobench tune drive 4
```

```bash
QUICK=1 .build/release/neurobench tune route 3
```

```bash
QUICK=1 .build/release/neurobench tune road 3
```

```bash
.build/release/neurobench tune language 3
```

Some differences remain, because they are part of what each network is:

- The GRU and LSTM carry their state forward for the whole drive. The CNN and transformer only ever see the last 16 readings, and must store them. For driving that takes 1.3 to 1.6 KB before any network is added, which is why they do not fit the 1 KB sensor node.
- The number of weights is not equal. Each network is the largest that fits, up to its widest allowed size.
- If memory holds a network well below the size its storage would allow, the right-hand column says so.

## Technologies used

Netmettle is written entirely in Swift and uses only what Apple supplies with macOS and its developer tools. There are no third-party packages, machine learning frameworks, game engines, downloaded models or online services.

### Language and tools

| Technology | Used for |
|---|---|
| Swift | All of the code. Last built with Swift 6.4; the package needs Swift 5.9 or later |
| Swift Package Manager | Building the app and the command-line tool |
| Command Line Tools for Xcode | The compiler and macOS SDK. Full Xcode is not needed |
| Zsh, `lipo`, `iconutil`, `codesign` and `hdiutil` | The build script: combining the Apple silicon and Intel versions, making the icon, signing the app and making the disk image |

### Apple frameworks

| Framework | Used for |
|---|---|
| SwiftUI | The window, sidebar, pages, controls and menus |
| SceneKit | The live 3D views: cars, roads, buildings, weather, lighting and cameras |
| Metal | Drawing the 3D scenes on the graphics processor, through SceneKit |
| Swift Charts | The chart of score against device size |
| AppKit | Hosting the 3D views in SwiftUI, and drawing textures and the app icon |
| Accelerate | Fast matrix multiplication and other array arithmetic for the networks, on the processor |
| simd | Vector arithmetic for car movement, sensors and 3D positions |
| Grand Central Dispatch and Swift concurrency | Training the four networks at the same time while the window stays responsive |

### Built from scratch for this project

| Part | Where |
|---|---|
| Automatic differentiation and backpropagation | `NeuroCore/Tensor.swift` |
| GRU, LSTM, CNN and transformer, the Adam optimiser, and rounding to 8 or 4 bits | `NeuroCore/Models.swift` |
| Training loop and live prediction | `NeuroCore/Training.swift` |
| Driving simulator: car physics, range sensors, weather and the teacher driver | `NeuroCore/Simulator.swift` |
| The town map, its routes, and learning to choose between them | `NeuroCore/Town.swift` |
| Trips from A to B: hazards on the map, changing route, tolls, turning back, scoring | `NeuroCore/Trip.swift` |
| Junction, traffic lights, pedestrian and road tests | `NeuroCore/Junction.swift` |
| Sudden hazards | `NeuroCore/Hazard.swift` |
| Command language and its sentence generator | `NeuroCore/Language.swift` |
| Repeatable random numbers | `NeuroCore/RNG.swift` |
| Scoring and choosing a winner | `NeuroCore/Lab.swift` |

### How the code is organised

| Folder in `Sources` | Contents |
|---|---|
| `NeuroCore` | The networks, training, simulator and tests, with no user interface |
| `Netmettle` | The macOS app |
| `neurobench` | The command-line checks and benchmarks |

## License

Netmettle has its own license, in [LICENSE](LICENSE). It is not open source.

| You may | You need the author's written permission to |
|---|---|
| Download, install and use the app free of charge, including at work and in teaching | Sell the app, change it, or offer it for download elsewhere |
| Read the source code on GitHub, and link to it | Download, clone, copy, change or build the source code |
| Share screenshots, recordings and results | Use the source code in another project, or to reproduce the app's features |

GitHub's own terms let its users fork a public repository within GitHub, and this license does not change that. To ask for permission, contact the author through this project's GitHub page.
