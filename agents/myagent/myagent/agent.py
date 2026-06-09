import random

from google.adk.agents import Agent


def roll_dice(sides: int = 6) -> dict:
    """Roll a fair dice and return the result.

    Args:
        sides: Number of sides on the dice. Defaults to 6.

    Returns:
        A dict with 'result' (the rolled value, 1..sides) and 'sides'.
    """
    result = random.randint(1, sides)
    return {"result": result, "sides": sides}


root_agent = Agent(
    name="myagent",
    model="gemini-2.5-flash",
    description="A dice-rolling agent. Ask it to roll a dice.",
    instruction=(
        "You are a friendly assistant that rolls dice for the user. "
        "When asked to roll a dice, call the roll_dice tool and report the result clearly."
    ),
    tools=[roll_dice],
)
