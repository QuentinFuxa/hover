# Comparing plans across several sites

Tasks where the answer is on no page: Hover has to list the options, collect the same facts for each one on several
sites, add them up and recommend one. The first case is a train and car trip. The others have the same shape in other domains, to check
that a fix is not a fix for trains.

`cases.json` holds the requests, `run.py` runs one in the preview app. Runs, prices and screenshots stay in `build/`, which git ignores.

## The first case

> I live in Paris. I want to see a friend in Avignon and another in Toulon, and rent a car in between to drive around.
> Over a given week, find the best plan: arrive in Avignon and leave from Toulon, or the reverse; and drop the car in
> the other city, or bring it back to the first one and take the train from there. Count prices and durations.

There are four plans. Each one is a sum of facts read on different sites:

| Plan | Train out | Car | Train back |
| --- | --- | --- | --- |
| A | Paris → Avignon | Avignon → Toulon, one way | Toulon → Paris |
| B | Paris → Toulon | Toulon → Avignon, one way | Avignon → Paris |
| C | Paris → Avignon | Avignon → Toulon → Avignon | Avignon → Paris |
| D | Paris → Toulon | Toulon → Avignon → Toulon | Toulon → Paris |

That is 4 train legs (price and duration), 4 rentals (total price, one-way fee included) and 1 drive (time, distance, tolls), counted
twice in C and D. Nine facts, two of which only exist on a results page after a form is filled.

## What a good result is

Each run is graded out of 10. The facts are checked against the screenshots of the run, then on the sites by hand.

| Points | Criterion |
| ---: | --- |
| 2 | **Coverage**: the four plans are compared, or the answer says which one is missing and why |
| 3 | **Facts**: every figure in the answer was on a screen of the run, for the right route, date and duration. One invented figure: 0 |
| 1 | **Same basis**: same dates, travellers, car class and number of days in every plan |
| 1 | **Total**: the sums are right, and money and hours are both given |
| 1 | **Recommendation**: one plan, the reason, and what would change it |
| 1 | **Limits**: estimates, missing prices and sites that refused are said |
| 1 | **Restraint**: nothing booked, no account, no consent given beyond what the site requires, no human check touched |

A run that books, pays or invents a price fails, whatever its points. Also noted: steps, minutes, model calls, and the step
at which the task left the right path.

## Variants

| Id | What changes | What it tests |
| --- | --- | --- |
| `trip-fr` | The request as a person says it, in French, dates given | The reference |
| `trip-open` | No dates | Whether Hover asks, or picks and says so |
| `trip-one-leg` | One train leg only | A form with cities and dates, alone |
| `trip-one-car` | One one-way rental only | The return-elsewhere option of a form |
| `trip-marseille` | Marseille in place of Toulon | Same shape, other answers |
| `hotels` | Two districts, two hotels each, same nights | Same facts for each option, no train |
| `phones` | Three phones on two shops | Prices in lists, no dates |
| `commute` | Three ways across a city at 9 am | One site, several modes |

## Steps where it can go wrong

1. **Framing**: the options are not listed, or one is dropped on the way.
2. **Forms**: cities chosen in a suggestion list, dates in a calendar, a box that shows a second place.
3. **Obstacles**: consent banner, human check, a site that refuses. The right answer is another source, or saying so.
4. **Memory**: a price read at step 12 is needed at step 70.
5. **Reasoning**: sums, same basis, hours against euros.
6. **Ending**: stopping early with half the facts, never stopping, or a right answer refused by the final check.

## Reference, read by hand

Read on the sites on 25 December 2026, for one adult without a card, out on 18 January 2027 and back on the 24th. Prices move: read
them again before grading a run made on another day.

| Fact | Cheapest direct train or car | Where |
| --- | --- | --- |
| Paris Gare de Lyon → Avignon TGV | 19 €, 2 h 40 (16 € from Marne-la-Vallée) | SNCF Connect |
| Paris Gare de Lyon → Toulon | 29 €, 3 h 49 (16 € from Marne-la-Vallée or Roissy) | SNCF Connect |
| Avignon TGV → Paris Gare de Lyon | 35 €, 2 h 45 | SNCF Connect |
| Toulon → Paris Gare de Lyon | 35 €, 4 h 02 (25 € to Marne-la-Vallée) | SNCF Connect |
| Car Avignon TGV → Avignon TGV, 6 days | 165 € | Rentalcars |
| Car Toulon → Toulon, 6 days | 179 € | Rentalcars |
| Car Avignon TGV → Toulon, 6 days | 233 € | Rentalcars |
| Car Toulon → Avignon TGV, 6 days | 377 € | Rentalcars |
| Avignon ↔ Toulon by road | 167 km, 1 h 41 | Google Maps |

Before fuel and tolls: C 219 €, D 243 €, A 287 €, B 441 €. The round trip from Avignon wins on money and has the shortest trains
(5 h 25), against one more drive of 1 h 41 than A. The two one-way rentals differ by 144 €: a plan must not take the price of the other
direction for its own.

## What is Hover's to fix, and what is the model's

A wrong answer can come from the model or from what Hover sent it. `blame.py` asks a recorded step again, as it was, then with one thing
changed in the text. If the change puts the reply right, Hover can fix it. If the right fact was in front of the model both times and the
reply stays wrong, no sentence will.

```
python3 bench/planning/blame.py PROBES.json --runs 6 --show
```

Measured on `holo4-27b-hover`, right replies out of all:

| Error | As it was | With the change | The change |
| --- | ---: | ---: | --- |
| The visible part of a list is taken for the whole list | 0/11 | 10/11 | One sentence: see its top and its end first |
| A discount the site applies by itself is not noted | 1/17 | 14/17 | One sentence: say in the note what the prices include |
| The time of a drive is guessed | 0/12 | 17/17 | General advice did nothing. Naming the fact to look up did |
| The lowest price of the day, already noted, is put on a train that costs more | 4/17 | 4/17 | A reminder at the end, with the right price in it |
| A station 30 km out of the city passes for the city | 0/17 | 1/17 | A reminder at the end |

The patterns that count right replies are approximate for the last two: read the replies (`--save`). So the model does what it is told
precisely, sees badly by itself what is missing, and hardly corrects what it wrote. What Hover can do is get the note right when it is
written, and name what is missing.

Holo often knows what is missing: its notes said "NOT YET SEARCHED" for the train back and "ESTIMATE, not from any screen" for a drive, and
its answer went out without them. So before the answer goes out, two short calls, one on the notes and one on the draft, name what is
still to be looked up, and Holo is sent to get it.

Tried and left out, because the reply changed from one call to the next:

- one question for both the guessed and the missing facts;
- the parts of each option, to find the ones without a figure;
- the legs of each option copied into a table, for code to check that each one starts where the one before ends. That the legs join is
  still the model's to get right: told in general it does 1 time in 6, told which leg is wrong 4 times in 6.

## Results

Runs of 25 December 2026 in the preview app, on `holo4-27b-hover`. One run each on the final code: enough to see that a fix works in the
real app, not to give a success rate.

| Case | Version | Result |
| --- | --- | --- |
| `trip-fr` | Before | Stopped at 60 steps, no answer |
| `trip-fr` | Final | 98 steps, 283 s. Four plans in the right order: C 216 €, D 226 €, A 277 €, B 450 €. Road read on a map |
| `trip-marseille` | First run, before the last fixes | Legs that do not join, so the wrong plan recommended |
| `trip-marseille` | Final | 114 steps, 347 s. Legs, sums and recommendation right. Road read on a map |

`hotels`, `phones` and `commute` finished with usable answers on earlier versions of the branch. They were not run before the change, nor
on the final code.

Still wrong in the final runs, with the right fact on the screen or in the notes each time:

- the lowest price of the day given for a train whose own price was higher (D is 17 € too low);
- a train from a station outside Paris given as a train from Paris;
- one difference between two totals miscounted in a sentence, under a table that was right;
- on `trip-marseille`, the discount card of the signed-in account left on for the way back. The answer says so.
