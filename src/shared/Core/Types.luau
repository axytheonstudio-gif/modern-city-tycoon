--!strict
--[[
	Types.luau — Shared architectural type contracts for Modern City Tycoon.
	All gameplay authority (currency, building purchases, ownership, progression)
	remains strictly server-side; clients submit untrusted intent payloads only.
]]

export type Result<T, E> =
	{
		ok: true,
		value: T,
	}
	| {
		ok: false,
		err: E,
	}

export type ServerService = {
	Name: string,
	Priority: number?,
	Init: ((self: ServerService) -> ())?,
	Start: ((self: ServerService) -> ())?,
	OnPlayerAdded: ((self: ServerService, player: Player) -> ())?,
	OnPlayerRemoving: ((self: ServerService, player: Player) -> ())?,
}

export type ClientController = {
	Name: string,
	Priority: number?,
	Init: ((self: ClientController) -> ())?,
	Start: ((self: ClientController) -> ())?,
}

export type ValidatorFn = (value: any) -> (boolean, string?)

return table.freeze({})
