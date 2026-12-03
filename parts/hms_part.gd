class_name HeatManagementPart
extends ShipPart

## Total thermal energy capacity (kJ) of the ship's Main Thermal Bus before reaching 100% saturation.
@export var heat_capacity_kj: float = 100.0
## Peak radiative cooling power (kW) rejected into vacuum at redline temperature (Stefan-Boltzmann T^4).
@export var max_radiative_cooling_kw: float = 18.0
## Maximum one-way coolant transfer rate (kW) pulled from a full-tap module (hms_tap_fraction = 1.0)
## into the Main Thermal Bus. Heat arriving faster than this heats the struck/active part locally.
@export var transfer_rate_kw: float = 62.0
## When true, hitting 100% Main Bus saturation cuts off Overburn until cooled below recovery threshold.
## Set false on jailbroken/racing-spec HMS units to allow high-risk burns past 100% (risking meltdowns).
@export var overburn_safety_interlock: bool = true
