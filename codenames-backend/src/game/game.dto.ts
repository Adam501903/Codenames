import { Type } from 'class-transformer';
import {
  ArrayMaxSize,
  ArrayMinSize,
  IsBoolean,
  IsIn,
  IsInt,
  IsOptional,
  IsObject,
  IsString,
  Length,
  Matches,
  Max,
  Min,
  ValidateNested,
} from 'class-validator';
import { BOARD_SIZE, MAX_NUMBER, MAX_PLAYERS, MIN_PLAYERS, Team, TEAMS } from '../domain/codenames';

export class InitializePlayerDto {
  @IsString()
  @Length(1, 128)
  id!: string;

  @IsString()
  @Length(1, 48)
  name!: string;

  @IsOptional()
  @IsString()
  @Length(1, 128)
  avatar?: string;

  @IsOptional()
  @IsBoolean()
  isBot?: boolean;

  /** For all players or for none. */
  @IsOptional()
  @IsIn(TEAMS)
  team?: Team;
}

export class InitializeGameDto {
  @Type(() => Number)
  @IsInt()
  @Min(1)
  matchId!: number;

  @ArrayMinSize(MIN_PLAYERS)
  @ArrayMaxSize(MAX_PLAYERS)
  @ValidateNested({ each: true })
  @Type(() => InitializePlayerDto)
  players!: InitializePlayerDto[];

  @IsOptional()
  @IsBoolean()
  allowSpectating?: boolean;

  @IsOptional()
  @Matches(/^\d{1,20}$/)
  idempotencyKey?: string;

  @IsOptional()
  @IsObject()
  gameConfig?: Record<string, unknown>;
}

export class CreateLobbyDto {
  @IsString()
  @Length(1, 128)
  @Matches(/^[A-Za-z0-9_-]{1,128}$/)
  playerId!: string;

  @IsString()
  @Length(1, 48)
  name!: string;

  @IsOptional()
  @IsBoolean()
  isPrivate?: boolean;
}

export class JoinLobbyDto {
  @IsString()
  @Length(1, 128)
  @Matches(/^[A-Za-z0-9_-]{1,128}$/)
  playerId!: string;

  @IsString()
  @Length(1, 48)
  name!: string;

  @IsOptional()
  @Matches(/^\d{4}$/)
  passcode?: string;
}

export class LobbyPlayerDto {
  @IsString()
  @Length(1, 128)
  @Matches(/^[A-Za-z0-9_-]{1,128}$/)
  playerId!: string;
}

export class LobbyRoleDto extends LobbyPlayerDto {
  @IsIn(TEAMS)
  team!: Team;

  @IsBoolean()
  spymaster!: boolean;
}

export class CommandDto {
  @IsString()
  @Length(8, 80)
  @Matches(/^[A-Za-z0-9_-]+$/)
  actionId!: string;

  @IsInt()
  @Min(0)
  expectedRevision!: number;
}

/** The rules check the word itself. */
export class ClueDto extends CommandDto {
  @IsString()
  @Length(1, 200)
  clue!: string;

  @IsInt()
  @Min(0)
  @Max(MAX_NUMBER)
  number!: number;
}

export class GuessDto extends CommandDto {
  @IsInt()
  @Min(0)
  @Max(BOARD_SIZE - 1)
  card!: number;
}

export class AbandonDto {
  @IsString()
  @Length(1, 128)
  playerId!: string;

  @IsString()
  @IsIn(['ABANDON', 'AFK_KICK', 'DISCONNECT'])
  reason!: string;
}
