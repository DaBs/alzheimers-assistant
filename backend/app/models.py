"""The profile schema. Must stay identical to AssistantProfile in the Swift package.

tests/test_api.py checks that the profile bundled with the app validates here.
"""

from datetime import datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator


class Strict(BaseModel):
    model_config = ConfigDict(extra="forbid")


class Abilities(Strict):
    orientation: bool = True
    personalFacts: bool = True
    conversation: bool = False
    memoryHelp: bool = False


class Fact(Strict):
    topic: str = Field(min_length=1)
    text: str = Field(min_length=1)


class ScheduleItem(Strict):
    time: str = Field(pattern=r"^([01]\d|2[0-3]):[0-5]\d$")
    text: str = Field(min_length=1)
    weekdays: list[int] | None = None

    @field_validator("weekdays")
    @classmethod
    def iso_weekdays(cls, value: list[int] | None) -> list[int] | None:
        if value is not None and any(day < 1 or day > 7 for day in value):
            raise ValueError("weekdays must be 1 (Monday) to 7 (Sunday)")
        return value


class Phrases(Strict):
    didNotHear: str = Field(min_length=1)
    doNotKnow: str = Field(min_length=1)
    nothingPlanned: str = Field(min_length=1)


class SpeechSettings(Strict):
    rate: float = Field(default=0.85, ge=0.3, le=1.5)
    voiceIdentifier: str | None = None


class Profile(Strict):
    assistantName: str = Field(min_length=1)
    userName: str = Field(min_length=1)
    caregiverName: str = Field(min_length=1)
    timeZone: str = "Europe/Copenhagen"
    abilities: Abilities = Abilities()
    persona: str = ""
    facts: list[Fact] = []
    dailySchedule: list[ScheduleItem] = []
    phrases: Phrases
    speech: SpeechSettings = SpeechSettings()


class LogEntry(Strict):
    date: datetime
    heard: str
    said: str
    source: Literal["quickAnswer", "languageModel", "fallback"]


class LogBatch(Strict):
    entries: list[LogEntry] = Field(max_length=500)
