# Blue Collar

**The electrician, plumber, and cleaner simulator for inZOI.**

Blue Collar turns your Zoi into a tradesperson. Get licensed, pick up call-outs from the Freelancer app, travel to clients' homes across the city, and fix what's broken: dripping sinks, leaking baths, dead TVs, busted fridges, or a whole house that needs cleaning. Do good work and your rating climbs. Cut corners and the client will let you know.

## Features

- **A new Blue Collar tab in the Freelancer app** with 13 jobs across three trades: plumbing, electrical, and house cleaning.
- **Plumbing and Electrical licenses** you apply for from any computer or laptop.
- **Real house calls.** Every job sends you to a home somewhere in the city. The house is marked on the world map with a pulsing job icon, and on the minimap.
- **Things are actually broken.** When you arrive, the fixture you were called about breaks for real, sparks and all. You have to find it in the house and repair it with the game's own repair actions. Houses with several sinks or TVs pick one at random, so you may need to look around.
- **Your Housework skill matters.** Faster repairs, cleaner results, and fewer disasters as you improve.
- **Job listings that come and go.** Each day, jobs open and close at different hours. Some days are busy, some are quiet, so it's worth checking the app.
- **Rewarded like any freelancer.** Quick work earns bonus pay, extra trust and a better chance of a tip, and your first completed job earns the "first freelance job" milestone.
- **Clients review your cleaning.** Two hours after a clean, the client tells you what they thought. Fall short of their standards and you'll be charged a penalty fee.
- **Not every call-out goes to plan.** Wrong addresses, prank listings, clients who change their mind, and repairs that go badly wrong all happen.

## Getting started

1. **Raise your Zoi's Housework skill to level 3.** Both licenses require it.
2. **Use a computer or laptop and choose "Apply for Plumbing License" or "Apply for Electrical License".** Your application is reviewed, and the result arrives about 2 hours later.
3. **Open the Freelancer app on your smartphone and go to the Blue Collar tab.** Accept a job you're qualified for.
4. **Travel to the client's house.** It's marked on the world map. You'll be let in when you arrive, even if no one is home.
5. **Do the work,** then head home or straight to the next call.

Cleaning jobs don't need a license, so you can start earning right away.

## Jobs

Pay depends on difficulty. Plumbing and electrical jobs need the matching license, and harder ones unlock as your license grade rises with completed jobs and trust. Cleaning jobs need no license, so any of them can be taken at any time. Just make sure your Housework is up to the client's standards (see below). Every job has a time limit, and finishing well inside it earns a bonus.

| Job | Trade | Difficulty | Time limit |
|---|---|---|---|
| Repair Leaking Sink | Plumbing | Easy | 3 hours |
| Repair Leaking Bath | Plumbing | Normal | 3 hours |
| Repair Broken Toilet | Plumbing | Hard | 3.5 hours |
| Repair Sink and Toilet | Plumbing | Expert | 4.5 hours |
| Repair Broken Fridge | Electrical | Easy | 3 hours |
| Repair Broken Computer | Electrical | Easy | 3 hours |
| Repair Broken Television | Electrical | Normal | 3 hours |
| Repair Broken Range | Electrical | Hard | 3.5 hours |
| Repair TV and Fridge | Electrical | Expert | 4.5 hours |
| Quick House Clean | Cleaning | Easy | 3 hours |
| Standard House Clean | Cleaning | Normal | 3.5 hours |
| Deep House Clean | Cleaning | Hard | 4 hours |
| Full House Clean | Cleaning | Expert | 5 hours |

| Difficulty | Base pay |
|---|---|
| Easy | 150–260 Meow |
| Normal | 320–420 Meow |
| Hard | 420–560 Meow |
| Expert | 640–780 Meow |

## How a job works

**Repairs.** The fixture you were called about breaks when you arrive. Find it and use its Repair action. The job counts the moment the repair is done, so feel free to celebrate afterwards. Two-fixture jobs break both at once, and you can fix them in either order. A "sink" can be a kitchen sink or a bathroom washstand.

**Cleaning.** Once you're inside the client's home, the dirt appears and the "Clean the Floors" action becomes available on your Zoi. Bigger cleans also need chores done around the house: clean dirty objects, do the laundry, freshen up beds, and take out the trash. You'll need a vacuum, broom, or mop on the lot. Two hours after you finish, the client reviews your work against the Housework level they expect, from 3 for a quick clean up to 6 for a full house clean.

**Getting in.** You're let through the client's doors while you work, and you keep access until you've left the lot.

## When things go wrong

- **Wrong address.** The listed lot is empty. The job is called off and your rating isn't affected.
- **Prank listing.** The job is at your own home. It's called off with no effect on your rating.
- **The client changed their mind.** The house doesn't have the fixture, or the cleaning tools, the job needs. The job is called off with no effect on your rating.
- **A ruined appliance.** Electrical repairs on TVs, PCs and fridges can fail below Housework level 8, leaving the appliance as garbage. The job fails on the spot, the unhappy client charges you 100 Meow, and you lose trust.
- **Electric shock.** A failed electrical repair carries a small risk of a fatal shock. **Licensed electricians are protected**, so get your Electrical License before you start poking at TVs.
- **Running out of time.** The job fails and you lose trust.
- **A bad cleaning review.** If your Housework is below what the client expected, you're charged a 100 Meow penalty.

## Tips

- Be quick. Finishing within 60–90% of the time limit pays 7–10% extra, earns extra trust and makes a tip more likely.
- Raise Housework before taking on Hard and Expert jobs: you'll repair faster, ruin fewer appliances, and pass more cleaning reviews.
- Can't find the broken fixture? Look for the sparks, and check every room. Big houses can have several sinks or TVs.
- The listings change over the day. If there's nothing for you right now, check back in an hour or two.

## Compatibility

- Adds new data rows and a small Lua script; no vanilla jobs are removed.
- It does make small changes to some shared game data:
  - The repair interactions for sinks, washstands, baths, toilets, TVs, PCs, ranges and fridges get extra tags, so the job can count them.
  - The vanilla electric-shock script gets a check for the Electrical License.
  - Mods that rewrite those same rows may conflict.
- Text is in English.

## Credits

Made by Bitfreak Software for the inZOI ModKit contest.
