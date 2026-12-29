// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {Seal} from "src/Seal.sol";

/// @dev Test-only contract caller. Each method is one on-chain transaction boundary.
contract SealCaller {
    function transfer(Seal token, address to, uint256 amount) external returns (bool) {
        return token.transfer(to, amount);
    }

    function approve(Seal token, address spender, uint256 amount) external returns (bool) {
        return token.approve(spender, amount);
    }

    function transferFrom(Seal token, address from, address to, uint256 amount) external returns (bool) {
        return token.transferFrom(from, to, amount);
    }

    function transferFromTwice(Seal token, address from, address to, uint256 amount) external {
        require(token.transferFrom(from, to, amount));
        require(token.transferFrom(from, to, amount));
    }
}

/// @dev Supplements the original suite with allowance boundaries and multi-call properties.
/// forge-config: default.fuzz.runs = 1000
contract SealPropertiesTest is Test {
    uint256 internal constant SUPPLY = 1_000_000_000 * 10 ** 18;

    Seal internal token;
    address internal alice;
    address internal bob;
    address internal spender;

    function setUp() public {
        alice = makeAddr("property holder");
        bob = makeAddr("property recipient");
        spender = makeAddr("property spender");
        vm.prank(alice, alice);
        token = new Seal();
    }

    function test_nearMaximumAllowanceIsFinite() public {
        _approve(type(uint256).max - 1);
        _spend(1);
        assertEq(token.allowance(alice, spender), type(uint256).max - 2);
        _spend(SUPPLY - 1);
        assertEq(token.allowance(alice, spender), type(uint256).max - 1 - SUPPLY);
        assertEq(token.balanceOf(alice), 0);
        assertEq(token.balanceOf(bob), SUPPLY);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function test_infiniteAllowanceCannotTransferMaximumUint() public {
        _approve(type(uint256).max);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, alice, SUPPLY, type(uint256).max)
        );
        vm.prank(spender);
        token.transferFrom(alice, bob, type(uint256).max);
        assertEq(token.allowance(alice, spender), type(uint256).max);
        assertEq(token.balanceOf(alice), SUPPLY);
        assertEq(token.balanceOf(bob), 0);
        // The rejection must not prevent a later full-balance transfer.
        _spend(SUPPLY);
        assertEq(token.balanceOf(bob), SUPPLY);
        assertEq(token.allowance(alice, spender), type(uint256).max);
    }

    function test_delegatedSelfTransferStillRequiresBalance() public {
        _approve(SUPPLY + 1);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, alice, SUPPLY, SUPPLY + 1)
        );
        vm.prank(spender);
        token.transferFrom(alice, alice, SUPPLY + 1);
        assertEq(token.balanceOf(alice), SUPPLY);
        assertEq(token.allowance(alice, spender), SUPPLY + 1);
    }

    function test_zeroApprovalToZeroSpenderCannotAlterAnotherAllowance() public {
        _approve(1);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidSpender.selector, address(0)));
        vm.prank(alice);
        token.approve(address(0), 0);
        assertEq(token.allowance(alice, address(0)), 0);
        assertEq(token.allowance(alice, spender), 1);
        _spend(1);
        assertEq(token.balanceOf(bob), 1);
    }

    function test_infiniteApprovalDoesNotPermitZeroReceiverAtZeroAmount() public {
        _approve(type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
        vm.prank(spender);
        token.transferFrom(alice, address(0), 0);
        assertEq(token.allowance(alice, spender), type(uint256).max);
        assertEq(token.balanceOf(alice), SUPPLY);
        assertEq(token.balanceOf(address(0)), 0);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function test_regrantAfterInfiniteRevocationUsesOnlyNewLimit() public {
        _approve(type(uint256).max);
        _spend(1);
        _approve(0);
        _approve(7);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, spender, 7, 8));
        vm.prank(spender);
        token.transferFrom(alice, bob, 8);
        assertEq(token.allowance(alice, spender), 7);
        _spend(7);
        assertEq(token.allowance(alice, spender), 0);
        assertEq(token.balanceOf(alice), SUPPLY - 8);
        assertEq(token.balanceOf(bob), 8);
    }

    function test_approvalsAreNotTransitive() public {
        vm.prank(alice);
        assertTrue(token.approve(bob, 10));
        vm.prank(bob);
        assertTrue(token.approve(spender, 10));
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, spender, 0, 1));
        vm.prank(spender);
        token.transferFrom(alice, spender, 1);
        assertEq(token.balanceOf(alice), SUPPLY);
        assertEq(token.balanceOf(spender), 0);
        assertEq(token.allowance(alice, bob), 10);
        assertEq(token.allowance(bob, spender), 10);
    }

    function test_contractTransferDebitsImmediateCallerNotOrigin() public {
        SealCaller caller = new SealCaller();
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, address(caller), 0, 1));
        vm.prank(alice, alice);
        caller.transfer(token, bob, 1);
        assertEq(token.balanceOf(alice), SUPPLY);
        assertEq(token.balanceOf(bob), 0);

        vm.prank(alice);
        assertTrue(token.transfer(address(caller), 1));
        vm.prank(alice, alice);
        assertTrue(caller.transfer(token, bob, 1));
        assertEq(token.balanceOf(address(caller)), 0);
        assertEq(token.balanceOf(bob), 1);
        assertEq(token.balanceOf(alice), SUPPLY - 1);
    }

    function test_contractApprovalBelongsToImmediateCallerNotOrigin() public {
        SealCaller caller = new SealCaller();
        _approve(10);
        vm.expectEmit(true, true, false, true, address(token));
        emit IERC20.Approval(address(caller), spender, 20);
        vm.prank(alice, alice);
        assertTrue(caller.approve(token, spender, 20));
        assertEq(token.allowance(address(caller), spender), 20);
        assertEq(token.allowance(alice, spender), 10);
        assertEq(token.balanceOf(alice), SUPPLY);
    }

    function test_contractSpendingRequiresItsOwnAllowanceNotOrigins() public {
        SealCaller caller = new SealCaller();
        _approve(10);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, address(caller), 0, 1));
        vm.prank(spender, spender);
        caller.transferFrom(token, alice, bob, 1);
        assertEq(token.allowance(alice, spender), 10);
        assertEq(token.balanceOf(alice), SUPPLY);
        assertEq(token.balanceOf(bob), 0);

        vm.prank(alice);
        assertTrue(token.approve(address(caller), 1));
        vm.prank(spender, spender);
        assertTrue(caller.transferFrom(token, alice, bob, 1));
        assertEq(token.allowance(alice, address(caller)), 0);
        assertEq(token.allowance(alice, spender), 10);
        assertEq(token.balanceOf(bob), 1);
    }

    function test_failedSecondTransferRollsBackWholeTransaction() public {
        SealCaller caller = new SealCaller();
        vm.prank(alice);
        assertTrue(token.approve(address(caller), 100));
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, address(caller), 40, 60)
        );
        caller.transferFromTwice(token, alice, bob, 60);
        assertEq(token.balanceOf(alice), SUPPLY);
        assertEq(token.balanceOf(bob), 0);
        assertEq(token.allowance(alice, address(caller)), 100);
        caller.transferFromTwice(token, alice, bob, 50);
        assertEq(token.balanceOf(alice), SUPPLY - 100);
        assertEq(token.balanceOf(bob), 100);
        assertEq(token.allowance(alice, address(caller)), 0);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function test_roundTripAtZeroOneWeiAndFullSupply() public {
        uint256[4] memory amounts = [uint256(0), 1, SUPPLY - 1, SUPPLY];
        for (uint256 i; i < amounts.length; ++i) {
            _roundTrip(amounts[i]);
        }
    }

    function testFuzz_transferRoundTripHasNoTaxOrDust(uint256 rawAmount) public {
        _roundTrip(bound(rawAmount, 0, SUPPLY));
    }

    function testFuzz_returningTokensCannotRestoreSpentAllowance(uint256 rawApproval, uint256 rawFirstSpend) public {
        uint256 approval = bound(rawApproval, 1, SUPPLY);
        uint256 first = bound(rawFirstSpend, 0, approval);
        _approve(approval);
        _spend(first);
        vm.prank(bob);
        assertTrue(token.transfer(alice, first));
        assertEq(token.allowance(alice, spender), approval - first);
        _spend(approval - first);
        vm.prank(bob);
        assertTrue(token.transfer(alice, approval - first));
        assertEq(token.balanceOf(alice), SUPPLY);
        assertEq(token.balanceOf(bob), 0);
        assertEq(token.allowance(alice, spender), 0);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, spender, 0, 1));
        vm.prank(spender);
        token.transferFrom(alice, bob, 1);
        assertEq(token.balanceOf(alice), SUPPLY);
        assertEq(token.balanceOf(bob), 0);
    }

    function testFuzz_balanceFailurePreservesAnySufficientAllowance(
        uint256 rawBalance,
        uint256 rawAmount,
        uint256 rawAllowance
    ) public {
        uint256 balance = bound(rawBalance, 0, SUPPLY);
        vm.prank(alice);
        assertTrue(token.transfer(bob, SUPPLY - balance));
        uint256 amount = bound(rawAmount, balance + 1, type(uint256).max);
        uint256 approval = bound(rawAllowance, amount, type(uint256).max);
        _approve(approval);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, alice, balance, amount));
        vm.prank(spender);
        token.transferFrom(alice, bob, amount);
        assertEq(token.allowance(alice, spender), approval);
        assertEq(token.balanceOf(alice), balance);
        assertEq(token.balanceOf(bob), SUPPLY - balance);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function testFuzz_delegatedSelfTransferSpendsOnlyAllowance(uint256 rawAmount, bool unlimited) public {
        uint256 amount = bound(rawAmount, 0, SUPPLY);
        uint256 approval = unlimited ? type(uint256).max : amount;
        _approve(approval);
        vm.expectEmit(true, true, false, true, address(token));
        emit IERC20.Transfer(alice, alice, amount);
        vm.prank(spender);
        assertTrue(token.transferFrom(alice, alice, amount));
        assertEq(token.balanceOf(alice), SUPPLY);
        assertEq(token.balanceOf(spender), 0);
        assertEq(token.allowance(alice, spender), unlimited ? type(uint256).max : 0);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function testFuzz_emptyHolderCanApproveAndSpendAfterFunding(uint256 rawAmount) public {
        uint256 amount = bound(rawAmount, 1, SUPPLY);
        vm.prank(bob);
        assertTrue(token.approve(spender, amount));
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, bob, 0, amount));
        vm.prank(spender);
        token.transferFrom(bob, alice, amount);
        assertEq(token.allowance(bob, spender), amount);
        vm.prank(alice);
        assertTrue(token.transfer(bob, amount));
        vm.prank(spender);
        assertTrue(token.transferFrom(bob, alice, amount));
        assertEq(token.allowance(bob, spender), 0);
        assertEq(token.balanceOf(bob), 0);
        assertEq(token.balanceOf(alice), SUPPLY);
    }

    function _approve(uint256 amount) internal {
        vm.prank(alice);
        assertTrue(token.approve(spender, amount));
    }

    function _spend(uint256 amount) internal {
        vm.prank(spender);
        assertTrue(token.transferFrom(alice, bob, amount));
    }

    function _roundTrip(uint256 amount) internal {
        vm.prank(alice);
        assertTrue(token.transfer(bob, amount));
        assertEq(token.balanceOf(alice), SUPPLY - amount);
        assertEq(token.balanceOf(bob), amount);
        vm.prank(bob);
        assertTrue(token.transfer(alice, amount));
        assertEq(token.balanceOf(alice), SUPPLY);
        assertEq(token.balanceOf(bob), 0);
        assertEq(token.totalSupply(), SUPPLY);
    }
}
