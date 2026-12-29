// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {Seal} from "../src/Seal.sol";

/// @dev Models a closed set of holders using only the public ERC-20 interface.
/// Valid and invalid amounts are derived from the model, never from token state.
/// Expected reverts are consumed explicitly; unexpected reverts fail the campaign.
contract SealHandler is Test {
    Seal public immutable token;
    address[4] public actors;
    mapping(address => uint256) public expectedBalance;
    mapping(address => mapping(address => uint256)) public expectedAllowance;

    constructor(Seal token_, address[4] memory actors_) {
        token = token_;
        actors = actors_;
        expectedBalance[actors_[0]] = 1_000_000_000 * 10 ** 18;
    }

    function transfer(uint256 fromSeed, uint256 toSeed, uint256 rawAmount) external {
        address from = actors[fromSeed % actors.length];
        address to = actors[toSeed % actors.length];
        uint256 amount = bound(rawAmount, 0, expectedBalance[from]);
        _move(from, to, amount);
    }

    function approve(uint256 ownerSeed, uint256 spenderSeed, uint256 amount, bool unlimited) external {
        address owner = actors[ownerSeed % actors.length];
        address spender = actors[spenderSeed % actors.length];
        if (unlimited) amount = type(uint256).max;
        _approve(owner, spender, amount);
    }

    function transferFrom(uint256 fromSeed, uint256 toSeed, uint256 spenderSeed, uint256 rawAmount) external {
        address from = actors[fromSeed % actors.length];
        address to = actors[toSeed % actors.length];
        address spender = actors[spenderSeed % actors.length];
        uint256 approved = expectedAllowance[from][spender];
        uint256 available = expectedBalance[from];
        uint256 amount = bound(rawAmount, 0, approved < available ? approved : available);
        _spend(from, to, spender, amount);
    }

    /// @dev Always exercises a nonzero delegated transfer, even early in a sequence.
    function approveAndSpend(uint256 fromSeed, uint256 toSeed, uint256 rawAmount, bool unlimited) external {
        address from = _fundedActor(fromSeed);
        address to = actors[toSeed % actors.length];
        address spender = actors[(fromSeed % actors.length + 1) % actors.length];
        uint256 amount = bound(rawAmount, 1, expectedBalance[from]);
        _approve(from, spender, unlimited ? type(uint256).max : amount);
        _spend(from, to, spender, amount);
    }

    /// @dev Full balances, including one-wei balances, must remain transferable.
    function transferAll(uint256 fromSeed, uint256 toSeed) external {
        address from = _fundedActor(fromSeed);
        address to = _otherActor(from, toSeed);
        _move(from, to, expectedBalance[from]);
        assertEq(token.balanceOf(from), 0, "full transfer left tokens behind");
    }

    function roundTrip(uint256 fromSeed, uint256 toSeed, uint256 rawAmount) external {
        address from = _fundedActor(fromSeed);
        address to = _otherActor(from, toSeed);
        uint256 fromBefore = expectedBalance[from];
        uint256 toBefore = expectedBalance[to];
        uint256 amount = bound(rawAmount, 1, fromBefore);
        _move(from, to, amount);
        // Check the intermediate state too: a silent no-op must not pass a round trip.
        assertEq(token.balanceOf(from), fromBefore - amount);
        assertEq(token.balanceOf(to), toBefore + amount);
        _move(to, from, amount);
        assertEq(token.balanceOf(from), fromBefore);
        assertEq(token.balanceOf(to), toBefore);
    }

    function transferOverBalance(uint256 fromSeed, uint256 toSeed, uint256 rawAmount) external {
        address from = actors[fromSeed % actors.length];
        address to = actors[toSeed % actors.length];
        uint256 balance = expectedBalance[from];
        uint256 amount = bound(rawAmount, balance + 1, type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, from, balance, amount));
        vm.prank(from);
        token.transfer(to, amount);
        // No model updates on failure: the invariant checks every balance and allowance.
    }

    function transferFromOverBalance(uint256 fromSeed, uint256 spenderSeed, uint256 rawAmount, bool unlimited)
        external
    {
        address from = actors[fromSeed % actors.length];
        address spender = actors[spenderSeed % actors.length];
        address to = _otherActor(from, spenderSeed);
        uint256 balance = expectedBalance[from];
        uint256 amount = bound(rawAmount, balance + 1, type(uint256).max);
        _approve(from, spender, unlimited ? type(uint256).max : amount);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, from, balance, amount));
        vm.prank(spender);
        token.transferFrom(from, to, amount);
    }

    function transferFromOverAllowance(uint256 fromSeed, uint256 spenderSeed, uint256 rawAmount) external {
        address from = _fundedActor(fromSeed);
        address spender = actors[spenderSeed % actors.length];
        address to = _otherActor(from, spenderSeed);
        uint256 amount = bound(rawAmount, 1, expectedBalance[from]);
        _approve(from, spender, amount - 1);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, spender, amount - 1, amount)
        );
        vm.prank(spender);
        token.transferFrom(from, to, amount);
    }

    function revokeAndAttemptSpend(uint256 fromSeed, uint256 spenderSeed) external {
        address from = _fundedActor(fromSeed);
        address spender = actors[spenderSeed % actors.length];
        address to = _otherActor(from, spenderSeed);
        _approve(from, spender, 0);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, spender, 0, 1));
        vm.prank(spender);
        token.transferFrom(from, to, 1);
    }

    /// @dev All three public mutators reject a zero recipient/spender, even for zero amounts.
    function invalidAddress(uint256 fromSeed, uint256 spenderSeed, uint256 rawAmount, uint8 operation) external {
        address from = actors[fromSeed % actors.length];
        address spender = actors[spenderSeed % actors.length];
        uint256 amount = bound(rawAmount, 0, expectedBalance[from]);
        if (operation % 3 == 0) {
            vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
            vm.prank(from);
            token.transfer(address(0), amount);
        } else if (operation % 3 == 1) {
            _approve(from, spender, amount);
            vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
            vm.prank(spender);
            token.transferFrom(from, address(0), amount);
        } else {
            vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidSpender.selector, address(0)));
            vm.prank(from);
            token.approve(address(0), rawAmount);
        }
    }

    function _approve(address owner, address spender, uint256 amount) internal {
        vm.expectEmit(true, true, false, true, address(token));
        emit IERC20.Approval(owner, spender, amount);
        vm.prank(owner);
        assertTrue(token.approve(spender, amount));
        expectedAllowance[owner][spender] = amount;
    }

    function _move(address from, address to, uint256 amount) internal {
        vm.expectEmit(true, true, false, true, address(token));
        emit IERC20.Transfer(from, to, amount);
        vm.prank(from);
        assertTrue(token.transfer(to, amount));
        expectedBalance[from] -= amount;
        expectedBalance[to] += amount;
    }

    function _spend(address from, address to, address spender, uint256 amount) internal {
        uint256 approved = expectedAllowance[from][spender];
        vm.expectEmit(true, true, false, true, address(token));
        emit IERC20.Transfer(from, to, amount);
        vm.prank(spender);
        assertTrue(token.transferFrom(from, to, amount));
        expectedBalance[from] -= amount;
        expectedBalance[to] += amount;
        if (approved != type(uint256).max) expectedAllowance[from][spender] -= amount;
    }

    function _fundedActor(uint256 seed) internal view returns (address) {
        for (uint256 i; i < actors.length; ++i) {
            address candidate = actors[(seed % actors.length + i) % actors.length];
            if (expectedBalance[candidate] != 0) return candidate;
        }
        revert("model lost the fixed supply");
    }

    function _otherActor(address from, uint256 seed) internal view returns (address) {
        uint256 index = seed % actors.length;
        if (actors[index] == from) index = (index + 1) % actors.length;
        return actors[index];
    }
}

/// @dev The original model now covers both successful calls and rejection atomicity.
/// forge-config: default.invariant.runs = 256
/// forge-config: default.invariant.depth = 128
contract SealInvariantTest is Test {
    uint256 internal constant SUPPLY = 1_000_000_000 * 10 ** 18;
    Seal internal token;
    SealHandler internal handler;
    address[4] internal actors;

    function setUp() public {
        actors = [makeAddr("holder one"), makeAddr("holder two"), makeAddr("holder three"), makeAddr("holder four")];
        token = new Seal();
        handler = new SealHandler(token, actors);
        assertTrue(token.transfer(actors[0], SUPPLY));

        bytes4[] memory selectors = new bytes4[](11);
        selectors[0] = SealHandler.transfer.selector;
        selectors[1] = SealHandler.approve.selector;
        selectors[2] = SealHandler.transferFrom.selector;
        selectors[3] = SealHandler.approveAndSpend.selector;
        selectors[4] = SealHandler.transferAll.selector;
        selectors[5] = SealHandler.roundTrip.selector;
        selectors[6] = SealHandler.transferOverBalance.selector;
        selectors[7] = SealHandler.transferFromOverBalance.selector;
        selectors[8] = SealHandler.transferFromOverAllowance.selector;
        selectors[9] = SealHandler.revokeAndAttemptSpend.selector;
        selectors[10] = SealHandler.invalidAddress.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        targetContract(address(handler));
    }

    function invariant_totalSupplyEqualsSumOfBalances() public view {
        uint256 sum;
        for (uint256 i; i < actors.length; ++i) {
            sum += token.balanceOf(actors[i]);
        }
        assertEq(sum, SUPPLY);
        assertEq(token.totalSupply(), SUPPLY);
        assertEq(token.balanceOf(address(0)), 0);
        assertEq(token.balanceOf(address(this)), 0);
        assertEq(token.balanceOf(address(handler)), 0);
        assertEq(token.balanceOf(address(token)), 0);
    }

    function invariant_balancesAndAllowancesMatchModel() public view {
        for (uint256 i; i < actors.length; ++i) {
            assertEq(token.balanceOf(actors[i]), handler.expectedBalance(actors[i]));
            assertEq(token.allowance(actors[i], address(0)), 0);
            assertEq(token.allowance(address(0), actors[i]), 0);
            for (uint256 j; j < actors.length; ++j) {
                assertEq(token.allowance(actors[i], actors[j]), handler.expectedAllowance(actors[i], actors[j]));
            }
        }
    }

    function invariant_metadataAndSupplyConstantStayFixed() public view {
        assertEq(token.name(), "Seal");
        assertEq(token.symbol(), "SEAL");
        assertEq(token.decimals(), 18);
        assertEq(token.INITIAL_SUPPLY(), SUPPLY);
    }

    /// @dev Deterministically reaches each handler and both sides of the allowance sentinel.
    /// Random selector counts alone cannot establish that useful transfers took place.
    function test_handlerExercisesSuccessAndFailureTransitions() public {
        handler.transfer(0, 1, 1);
        handler.approve(0, 2, 10, false);
        handler.transferFrom(0, 1, 2, 10);
        invariant_balancesAndAllowancesMatchModel();

        handler.approveAndSpend(0, 1, 1, true);
        assertEq(token.allowance(actors[0], actors[1]), type(uint256).max);
        handler.approveAndSpend(0, 1, 1, false);
        assertEq(token.allowance(actors[0], actors[1]), 0);
        handler.roundTrip(1, 2, 1);
        handler.transferAll(1, 2);
        assertEq(token.balanceOf(actors[1]), 0);
        invariant_balancesAndAllowancesMatchModel();

        handler.transferOverBalance(1, 2, 1);
        invariant_balancesAndAllowancesMatchModel();
        handler.transferFromOverBalance(1, 2, 1, false);
        invariant_balancesAndAllowancesMatchModel();
        handler.transferFromOverBalance(1, 2, type(uint256).max, true);
        invariant_balancesAndAllowancesMatchModel();
        handler.transferFromOverAllowance(0, 2, 2);
        invariant_balancesAndAllowancesMatchModel();
        handler.revokeAndAttemptSpend(0, 2);
        invariant_balancesAndAllowancesMatchModel();

        for (uint8 operation; operation < 3; ++operation) {
            handler.invalidAddress(0, 2, 0, operation);
            invariant_balancesAndAllowancesMatchModel();
            handler.invalidAddress(0, 2, 1, operation);
            invariant_balancesAndAllowancesMatchModel();
        }
        invariant_totalSupplyEqualsSumOfBalances();
        invariant_metadataAndSupplyConstantStayFixed();
    }
}
